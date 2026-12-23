package plugins

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"

	"xytro.site/canopy/runtime/core/internal/gitssh"
	"xytro.site/canopy/runtime/core/internal/registries"
	"github.com/go-git/go-git/v6"
	"github.com/go-git/go-git/v6/plumbing"
	"github.com/spf13/afero"
)

type Plugin struct {
	ID           string   `json:"id"`
	Name         string   `json:"name"`
	Capabilities []string `json:"capabilities"`
	Category     string   `json:"category"`
	Repo         string   `json:"repo"`
	Path         string   `json:"path,omitempty"`
	Author       string   `json:"author"`
	Description  string   `json:"description"`
	Dependencies []string `json:"dependencies,omitempty"`
	Compositors  []string `json:"compositors"`
	Distro       []string `json:"distro"`
	Screenshot   string   `json:"screenshot,omitempty"`
	RequiresDMS  string   `json:"requires_dms,omitempty"`
	Featured     bool     `json:"featured,omitempty"`
}

type GitClient interface {
	PlainClone(path string, url string) error
	Pull(path string) error
	OriginURL(path string) (string, error)
	HasUpdates(path string) (hasUpdates bool, localHash string, remoteHash string, err error)
	CurrentRevision(path string) (string, error)
	CheckoutRevision(path string, revision string) error
}

type realGitClient struct{}

// gitTimeout bounds every network operation the registry performs.
//
// go-git has no context on CloneOptions, so a DNS that blackholes the query -
// which is what a captive portal or a broken resolver looks like - leaves the
// clone waiting for a reply that never comes. The registry is asked for from the
// first-run wizard, so that wait is a page that never finishes. Run the call in
// a goroutine and give up on it; the caller then falls back to the bundled
// snapshot instead of hanging.
const gitTimeout = 20 * time.Second

func withTimeout(fn func() error) error {
	done := make(chan error, 1)
	go func() {
		defer func() {
			// A panic in the library must not take the runtime down.
			_ = recover()
		}()
		done <- fn()
	}()
	select {
	case err := <-done:
		return err
	case <-time.After(gitTimeout):
		return fmt.Errorf("git operation timed out after %s", gitTimeout)
	}
}

func (g *realGitClient) PlainClone(path string, url string) error {
	return withTimeout(func() error {
		_, err := git.PlainClone(path, &git.CloneOptions{
			URL:           url,
			Progress:      os.Stdout,
			ClientOptions: gitssh.ClientOptions(),
		})
		return err
	})
}

func (g *realGitClient) Pull(path string) error {
	return withTimeout(func() error {
		repo, err := git.PlainOpen(path)
		if err != nil {
			return err
		}

		worktree, err := repo.Worktree()
		if err != nil {
			return err
		}

		err = worktree.Pull(&git.PullOptions{ClientOptions: gitssh.ClientOptions()})
		if err != nil && !errors.Is(err, git.NoErrAlreadyUpToDate) {
			return err
		}

		return nil
	})
}

func (g *realGitClient) OriginURL(path string) (string, error) {
	repo, err := git.PlainOpen(path)
	if err != nil {
		return "", err
	}
	remote, err := repo.Remote("origin")
	if err != nil {
		return "", err
	}
	urls := remote.Config().URLs
	if len(urls) == 0 {
		return "", errors.New("origin remote has no URL")
	}
	return urls[0], nil
}

func (g *realGitClient) HasUpdates(path string) (bool, string, string, error) {
	repo, err := git.PlainOpen(path)
	if err != nil {
		return false, "", "", err
	}

	head, err := repo.Head()
	if err != nil {
		return false, "", "", err
	}

	remote, err := repo.Remote("origin")
	if err != nil {
		return false, "", "", err
	}

	refs, err := remote.List(&git.ListOptions{ClientOptions: gitssh.ClientOptions()})
	if err != nil {
		return false, "", "", err
	}

	var remoteHead string
	for _, ref := range refs {
		if ref.Name().IsBranch() {
			if ref.Name().Short() == "main" || ref.Name().Short() == "master" {
				remoteHead = ref.Hash().String()
				break
			}
		}
	}

	localHash := head.Hash()
	if remoteHead == "" {
		return false, localHash.String(), "", nil
	}
	if localHash.String() == remoteHead {
		return false, localHash.String(), remoteHead, nil
	}

	remoteCommit, err := repo.CommitObject(plumbing.NewHash(remoteHead))
	if errors.Is(err, plumbing.ErrObjectNotFound) {
		return true, localHash.String(), remoteHead, nil
	}
	if err != nil {
		return false, "", "", err
	}
	headCommit, err := repo.CommitObject(localHash)
	if err != nil {
		return false, "", "", err
	}
	contained, err := remoteCommit.IsAncestor(headCommit)
	if err != nil {
		return false, "", "", err
	}
	return !contained, localHash.String(), remoteHead, nil
}

func (g *realGitClient) CurrentRevision(path string) (string, error) {
	repo, err := git.PlainOpen(path)
	if err != nil {
		return "", err
	}
	head, err := repo.Head()
	if err != nil {
		return "", err
	}
	return head.Hash().String(), nil
}

func (g *realGitClient) CheckoutRevision(path string, revision string) error {
	if !gitCommitPattern.MatchString(revision) {
		return fmt.Errorf("invalid git revision %q", revision)
	}

	repo, err := git.PlainOpen(path)
	if err != nil {
		return err
	}
	hash := plumbing.NewHash(revision)
	if _, objectErr := repo.CommitObject(hash); objectErr != nil {
		if _, remoteErr := repo.Remote("origin"); remoteErr != nil {
			return fmt.Errorf("revision %s is not available in repository: %w", revision, objectErr)
		}
		fetchErr := repo.Fetch(&git.FetchOptions{ClientOptions: gitssh.ClientOptions()})
		if fetchErr != nil && fetchErr != git.NoErrAlreadyUpToDate {
			return fmt.Errorf("failed to fetch locked revision: %w", fetchErr)
		}
	}
	if _, err := repo.CommitObject(hash); err != nil {
		return fmt.Errorf("revision %s is not available in repository: %w", revision, err)
	}
	worktree, err := repo.Worktree()
	if err != nil {
		return err
	}
	return worktree.Reset(&git.ResetOptions{Commit: hash, Mode: git.HardReset})
}

type Registry struct {
	fs         afero.Fs
	cacheDir   string
	registries []registries.Source
	plugins    []Plugin
	git        GitClient
	maxAge     time.Duration
}

const registryMaxAge = 5 * time.Minute

func NewRegistry() (*Registry, error) {
	return NewRegistryWithFs(afero.NewOsFs())
}

func NewRegistryWithFs(fs afero.Fs) (*Registry, error) {
	sources, err := registries.Active(fs)
	if err != nil {
		return nil, err
	}
	return &Registry{
		fs:         fs,
		cacheDir:   getCacheDir(),
		registries: sources,
		git:        &realGitClient{},
		maxAge:     registryMaxAge,
	}, nil
}

func (r *Registry) stampPath(src registries.Source) string {
	return r.cacheDirFor(src) + ".pulled"
}

func (r *Registry) fresh(src registries.Source) bool {
	if r.maxAge <= 0 {
		return false
	}
	info, err := r.fs.Stat(r.stampPath(src))
	return err == nil && time.Since(info.ModTime()) < r.maxAge
}

func (r *Registry) touch(src registries.Source) {
	path := r.stampPath(src)
	if err := afero.WriteFile(r.fs, path, nil, 0o644); err != nil {
		return
	}
	now := time.Now()
	_ = r.fs.Chtimes(path, now, now)
}

func (r *Registry) cacheDirFor(src registries.Source) string {
	return filepath.Join(r.cacheDir, src.Name)
}

func getCacheDir() string {
	return filepath.Join(os.TempDir(), "dankdots-plugin-registry")
}

// seedFromBundle copies a registry snapshot shipped with the payload into the
// cache directory, so a machine with no network still has a plugin list.
//
// The snapshot is a plain directory of plugin JSON files - the same layout the
// clone produces - and is found next to the payload's share/ tree, or through
// CANOPY_PLUGIN_REGISTRY. It is only used when there is no cache at all: a
// stale clone is still better than a bundled one, and the next successful pull
// replaces it.
func (r *Registry) seedFromBundle(dir string) error {
	src := findBundleSnapshot()
	if src == "" {
		return fmt.Errorf("no bundled registry snapshot")
	}
	pluginsDir := filepath.Join(src, "plugins")
	entries, err := afero.ReadDir(r.fs, pluginsDir)
	if err != nil {
		return err
	}
	if err := r.fs.MkdirAll(filepath.Join(dir, "plugins"), 0o755); err != nil {
		return err
	}
	copied := 0
	for _, entry := range entries {
		if entry.IsDir() || filepath.Ext(entry.Name()) != ".json" {
			continue
		}
		data, err := afero.ReadFile(r.fs, filepath.Join(pluginsDir, entry.Name()))
		if err != nil {
			continue
		}
		if err := afero.WriteFile(r.fs, filepath.Join(dir, "plugins", entry.Name()), data, 0o644); err != nil {
			continue
		}
		copied++
	}
	if copied == 0 {
		return fmt.Errorf("bundled registry snapshot is empty")
	}
	return nil
}

func findBundleSnapshot() string {
	if p := os.Getenv("CANOPY_PLUGIN_REGISTRY"); p != "" {
		if ok, _ := afero.DirExists(afero.NewOsFs(), filepath.Join(p, "plugins")); ok {
			return p
		}
	}
	var candidates []string
	if exe, err := os.Executable(); err == nil {
		bin := filepath.Dir(exe)
		candidates = append(candidates,
			filepath.Join(bin, "..", "share", "canopy", "plugins-registry"),
			filepath.Join(bin, "..", "share", "canopy-go", "plugins-registry"),
		)
	}
	candidates = append(candidates,
		"/usr/local/share/canopy/plugins-registry",
		"/usr/local/share/canopy-go/plugins-registry",
		filepath.Join(os.Getenv("HOME"), ".local/share/canopy/plugins-registry"),
		filepath.Join(os.Getenv("HOME"), ".local/share/canopy-go/plugins-registry"),
	)
	fs := afero.NewOsFs()
	for _, c := range candidates {
		if ok, _ := afero.DirExists(fs, filepath.Join(c, "plugins")); ok {
			return c
		}
	}
	return ""
}

// A cached clone is reused only when its origin still matches the configured
// URL; renamed or re-pointed registries re-clone instead of pulling from the
// stale remote. A clone pulled within maxAge is used as is unless forced.
func (r *Registry) updateOne(src registries.Source, force bool) error {
	dir := r.cacheDirFor(src)
	// The official catalog is part of the payload, not a repository to clone.
	if strings.HasPrefix(src.URL, "bundle://") {
		if err := r.seedFromBundle(dir); err != nil {
			return fmt.Errorf("bundled plugin catalog: %w", err)
		}
		r.touch(src)
		return nil
	}
	exists, err := afero.DirExists(r.fs, dir)
	if err != nil {
		return fmt.Errorf("failed to check cache directory: %w", err)
	}

	if exists {
		origin, originErr := r.git.OriginURL(dir)
		if originErr == nil && origin == src.URL {
			if !force && r.fresh(src) {
				return nil
			}
			if r.git.Pull(dir) == nil {
				r.touch(src)
				return nil
			}
		}
		if err := r.fs.RemoveAll(dir); err != nil {
			return fmt.Errorf("failed to remove stale registry cache: %w", err)
		}
	}

	if err := r.fs.MkdirAll(filepath.Dir(dir), 0o755); err != nil {
		return fmt.Errorf("failed to create cache directory: %w", err)
	}
	if err := r.git.PlainClone(dir, src.URL); err != nil {
		// Offline, or the registry is unreachable. The payload ships a snapshot
		// of the official registry so a machine with no network still has a
		// plugin list to show - a first-run wizard that says "Couldn't load
		// plugins" on a plane is a broken wizard, not an honest one. The
		// snapshot is only used when there is no cache at all: a stale cache is
		// still better than a bundled one, and the next successful pull
		// replaces it.
		if seedErr := r.seedFromBundle(dir); seedErr == nil {
			return nil
		}
		return fmt.Errorf("failed to clone: %w", err)
	}
	r.touch(src)
	return nil
}

// A registry without a plugins/ directory is a valid themes-only registry.
func (r *Registry) loadPluginsFrom(dir string) ([]Plugin, error) {
	pluginsDir := filepath.Join(dir, "plugins")
	entries, err := afero.ReadDir(r.fs, pluginsDir)
	if err != nil {
		if os.IsNotExist(err) {
			return nil, nil
		}
		return nil, fmt.Errorf("failed to read plugins directory: %w", err)
	}

	var plugins []Plugin
	for _, entry := range entries {
		if entry.IsDir() || filepath.Ext(entry.Name()) != ".json" {
			continue
		}

		data, err := afero.ReadFile(r.fs, filepath.Join(pluginsDir, entry.Name()))
		if err != nil {
			continue
		}

		var plugin Plugin
		if err := json.Unmarshal(data, &plugin); err != nil {
			continue
		}

		if plugin.ID == "" {
			plugin.ID = strings.TrimSuffix(entry.Name(), ".json")
		}

		plugins = append(plugins, plugin)
	}
	return plugins, nil
}

// Pre-multi-registry caches were a single clone at the base dir; the per-name
// layout nests under it, so a leftover clone is deleted wholesale first.
func (r *Registry) resetLegacyCache() {
	if exists, _ := afero.DirExists(r.fs, filepath.Join(r.cacheDir, ".git")); exists {
		_ = r.fs.RemoveAll(r.cacheDir)
	}
}

// Update refreshes every configured registry, aggregating plugins in
// declaration order (first occurrence of an ID wins). A failing registry is
// reported in the joined error but does not block the others.
func (r *Registry) Update() error {
	return r.update(false)
}

// Refresh pulls every registry even when its clone is still fresh.
func (r *Registry) Refresh() error {
	return r.update(true)
}

func (r *Registry) update(force bool) error {
	unlock, err := registries.LockCache()
	if err != nil {
		return err
	}
	defer unlock()

	r.resetLegacyCache()
	r.plugins = []Plugin{}
	seen := make(map[string]struct{})
	var errs []error
	for _, src := range r.registries {
		if err := r.updateOne(src, force); err != nil {
			errs = append(errs, fmt.Errorf("registry %s: %w", src.Name, err))
			continue
		}
		plugins, err := r.loadPluginsFrom(r.cacheDirFor(src))
		if err != nil {
			errs = append(errs, fmt.Errorf("registry %s: %w", src.Name, err))
			continue
		}
		for _, p := range plugins {
			if _, dup := seen[p.ID]; dup {
				continue
			}
			seen[p.ID] = struct{}{}
			r.plugins = append(r.plugins, p)
		}
	}
	return errors.Join(errs...)
}

func (r *Registry) List() ([]Plugin, error) {
	if len(r.plugins) == 0 {
		if err := r.Update(); err != nil && len(r.plugins) == 0 {
			return nil, err
		}
	}

	return SortByFirstParty(r.plugins), nil
}

func (r *Registry) Search(query string) ([]Plugin, error) {
	allPlugins, err := r.List()
	if err != nil {
		return nil, err
	}

	if query == "" {
		return allPlugins, nil
	}

	return SortByFirstParty(FuzzySearch(query, allPlugins)), nil
}

func (r *Registry) Get(idOrName string) (*Plugin, error) {
	plugins, err := r.List()
	if err != nil {
		return nil, err
	}

	// First, try to find by ID (preferred method)
	for _, p := range plugins {
		if p.ID == idOrName {
			return &p, nil
		}
	}

	// Fallback to name for backward compatibility
	for _, p := range plugins {
		if p.Name == idOrName {
			return &p, nil
		}
	}

	return nil, fmt.Errorf("plugin not found: %s", idOrName)
}
