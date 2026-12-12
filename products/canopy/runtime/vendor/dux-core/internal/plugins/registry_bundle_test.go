package plugins

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/duxlabs-dev/dux-shell/core/internal/registries"
	"github.com/spf13/afero"
)

// A machine with no network must still get a plugin list. The registry clones
// from GitHub on first use; when that fails and there is no cache, the payload's
// bundled snapshot is copied in instead. Without it the first-run wizard says
// "Couldn't load plugins" with a raw git error on any machine that is offline.
func TestRegistryFallsBackToBundledSnapshot(t *testing.T) {
	fs := afero.NewOsFs()

	// A snapshot of two plugins, in the layout the clone produces.
	snap := filepath.Join(t.TempDir(), "plugins-registry")
	if err := os.MkdirAll(filepath.Join(snap, "plugins"), 0o755); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"alpha.json", "beta.json"} {
		body := `{"id":"` + name[:len(name)-5] + `","name":"` + name[:len(name)-5] + `"}`
		if err := os.WriteFile(filepath.Join(snap, "plugins", name), []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("CANOPY_PLUGIN_REGISTRY", snap)

	cache := filepath.Join(t.TempDir(), "cache")
	r := &Registry{
		fs:       fs,
		cacheDir: cache,
		git:      &failingGitClient{},
		maxAge:   0,
	}
	if err := r.seedFromBundle(filepath.Join(cache, "official")); err != nil {
		t.Fatalf("seedFromBundle: %v", err)
	}
	plugins, err := r.loadPluginsFrom(filepath.Join(cache, "official"))
	if err != nil {
		t.Fatalf("loadPluginsFrom: %v", err)
	}
	if len(plugins) != 2 {
		t.Fatalf("want 2 plugins from the snapshot, got %d", len(plugins))
	}
}

// The fallback is not just a helper: it is what updateOne reaches when the
// clone fails. A machine with no network must still get a plugin list, so the
// whole path is exercised here - clone fails, snapshot is seeded, List works.
func TestUpdateOneFallsBackToBundleWhenCloneFails(t *testing.T) {
	snap := filepath.Join(t.TempDir(), "plugins-registry")
	if err := os.MkdirAll(filepath.Join(snap, "plugins"), 0o755); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"alpha.json", "beta.json"} {
		body := `{"id":"` + name[:len(name)-5] + `","name":"` + name[:len(name)-5] + `"}`
		if err := os.WriteFile(filepath.Join(snap, "plugins", name), []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("CANOPY_PLUGIN_REGISTRY", snap)

	cache := filepath.Join(t.TempDir(), "cache")
	r := &Registry{
		fs:         afero.NewOsFs(),
		cacheDir:   cache,
		registries: []registries.Source{{Name: "official", URL: "https://example.invalid/registry.git"}},
		git:        &failingGitClient{},
		maxAge:     0,
	}
	if err := r.updateOne(r.registries[0], true); err != nil {
		t.Fatalf("updateOne should fall back to the bundle, got: %v", err)
	}
	plugins, err := r.loadPluginsFrom(filepath.Join(cache, "official"))
	if err != nil {
		t.Fatalf("loadPluginsFrom: %v", err)
	}
	if len(plugins) != 2 {
		t.Fatalf("want 2 plugins from the snapshot, got %d", len(plugins))
	}
}

// An empty snapshot is not a fallback, it is a mistake: seeding from it would
// leave a cache directory that looks valid and holds nothing.
func TestSeedFromBundleRefusesEmptySnapshot(t *testing.T) {
	snap := filepath.Join(t.TempDir(), "plugins-registry")
	if err := os.MkdirAll(filepath.Join(snap, "plugins"), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("CANOPY_PLUGIN_REGISTRY", snap)

	cache := filepath.Join(t.TempDir(), "cache")
	r := &Registry{fs: afero.NewOsFs(), cacheDir: cache, git: &failingGitClient{}}
	if err := r.seedFromBundle(filepath.Join(cache, "official")); err == nil {
		t.Fatal("want an error for an empty snapshot, got nil")
	}
}

type failingGitClient struct{}

func (f *failingGitClient) PlainClone(path string, url string) error { return os.ErrDeadlineExceeded }
func (f *failingGitClient) Pull(path string) error                   { return os.ErrDeadlineExceeded }
func (f *failingGitClient) OriginURL(path string) (string, error)    { return "", os.ErrNotExist }
func (f *failingGitClient) HasUpdates(path string) (bool, string, string, error) {
	return false, "", "", os.ErrDeadlineExceeded
}
func (f *failingGitClient) CurrentRevision(path string) (string, error) { return "", os.ErrNotExist }
func (f *failingGitClient) CheckoutRevision(path, revision string) error {
	return os.ErrDeadlineExceeded
}