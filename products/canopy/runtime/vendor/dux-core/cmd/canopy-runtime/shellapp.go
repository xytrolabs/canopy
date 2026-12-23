package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"

	"github.com/duxlabs-dev/dux-go/shellapp"
	"github.com/duxlabs-dev/dux-shell/core/internal/clipolicy"
	"github.com/duxlabs-dev/dux-shell/core/internal/gpu"
	"github.com/duxlabs-dev/dux-shell/core/internal/log"
	"github.com/duxlabs-dev/dux-shell/core/internal/server"
	"github.com/duxlabs-dev/dux-shell/core/internal/shellembed"
	"github.com/duxlabs-dev/dux-shell/core/internal/utils"
	"github.com/spf13/afero"
)

var shellApp = shellapp.New(shellapp.Config{
	ID:        "canopy",
	LegacyIDs: []string{"danklinux"},
	// Upper-case on purpose: the library builds the child environment as
	// EnvPrefix+"_SOCKET" verbatim and only upper-cases it when the field is
	// empty. The shell reads $CANOPY_SOCKET, so "Canopy" here would hand it
	// "Canopy_SOCKET" — a name nothing looks for, which silently costs the
	// shell its backend and every capability that depends on it (lyrics
	// included).
	EnvPrefix:              "CANOPY",
	QSAppID:                "dev.canopy.shell",
	Version:                Version,
	Embedded:               embeddedShell{},
	Boot:                   bootBackend,
	PreLaunch:              preLaunch,
	ExtraEnv:               dmsExtraEnv,
	OnUIExit:               logStartupFailure,
	SessionRestartExitCode: dmsSessionRestartExitCode,
	TryManagedRestart:      trySystemdRestart,
})

type embeddedShell struct{}

func (embeddedShell) Available() bool { return shellembed.Available() }

func (embeddedShell) Extract(baseDir string) (string, error) { return shellembed.Extract(baseDir) }

func (embeddedShell) Prune(baseDir, keep string) { shellembed.Prune(baseDir, keep) }

type dmsBackend struct {
	srv    *server.Server
	done   chan error
	cancel context.CancelFunc
}

// runtimeSocket is the backend's own IPC socket, published to the shell as
// CANOPY_RUNTIME_SOCKET.
//
// It cannot be CANOPY_SOCKET: canopywc already exports that name for *its*
// socket, and the shell is started by the compositor's autostart in a real
// session. The UI command appends its own CANOPY_SOCKET= after the inherited
// environment, so the process ends up with two entries and getenv() returns the
// first - the compositor's. The shell then speaks JSON IPC to the compositor,
// gets "Server unavailable", and loses every backend feature (weather, lyrics,
// portals, network). One variable per socket, and the collision cannot happen.
var runtimeSocket string

func (b *dmsBackend) SocketPath() string { return b.srv.SocketPath() }

func (b *dmsBackend) Close() {
	b.cancel()
	b.srv.Close()
}

func (b *dmsBackend) Done() <-chan error { return b.done }

func bootBackend(ctx context.Context) (shellapp.Backend, error) {
	server.CLIVersion = Version

	srv := server.New()
	if err := srv.Listen(); err != nil {
		return nil, err
	}
	runtimeSocket = srv.SocketPath()
	ctx, cancel := context.WithCancel(ctx)
	backend := &dmsBackend{srv: srv, done: make(chan error, 1), cancel: cancel}
	go srv.WaitReady(ctx)
	go func() {
		defer cancel()
		defer func() {
			if r := recover(); r != nil {
				backend.done <- fmt.Errorf("server panic: %v", r)
			}
		}()
		backend.done <- srv.Serve(false)
	}()

	return backend, nil
}

func preLaunch() {
	go printASCII()
	ensureFontCache()
}

// The elapsed-timer driver keeps the scrolling wallpaper spring in step above 60 Hz,
// but it makes every other animation jump after a dropped frame (#3837).
func scrollingWallpaperConfigured() bool {
	configDir, err := os.UserConfigDir()
	if err != nil {
		return false
	}
	data, err := os.ReadFile(filepath.Join(configDir, utils.ProductDir, "settings.json"))
	if err != nil {
		return false
	}
	return wantsSimpleAnimationDriver(data)
}

func wantsSimpleAnimationDriver(settings []byte) bool {
	var parsed struct {
		WallpaperFillMode string `json:"wallpaperFillMode"`
	}
	if json.Unmarshal(settings, &parsed) != nil {
		return false
	}
	return parsed.WallpaperFillMode == "Scrolling"
}

// Qt < 6.10 reserves a JS stack slot per object of the shell's whole type tree while
// creating it, which overflows the 4 MiB default and breaks early handlers (#4175).
const qmlJSStackSize = 16 << 20

func dmsExtraEnv(string) []string {
	var env []string
	if selfPath, err := os.Executable(); err == nil {
		env = append(env, "CANOPY_EXECUTABLE="+selfPath)
	}
	// The backend socket, under a name of its own. See runtimeSocket.
	if runtimeSocket != "" {
		env = append(env, "CANOPY_RUNTIME_SOCKET="+runtimeSocket)
	}
	// The compositor's socket, forwarded under a name that says what it is. In a
	// real session canopywc exports CANOPY_SOCKET, and the shell's window and
	// workspace service needs it; the backend socket above is a different thing.
	if compositorSocket := os.Getenv("CANOPY_SOCKET"); compositorSocket != "" && compositorSocket != runtimeSocket {
		env = append(env, "CANOPY_COMPOSITOR_SOCKET="+compositorSocket)
	}
	if os.Getenv("QSG_USE_SIMPLE_ANIMATION_DRIVER") == "" && scrollingWallpaperConfigured() {
		env = append(env, "QSG_USE_SIMPLE_ANIMATION_DRIVER=1")
	}
	if _, set := os.LookupEnv("MALLOC_CONF"); !set {
		env = append(env, "MALLOC_CONF=thp:never,narenas:4,dirty_decay_ms:3000")
	}
	if os.Getenv("QV4_JS_MAX_STACK_SIZE") == "" {
		env = append(env, "QV4_JS_MAX_STACK_SIZE="+strconv.Itoa(qmlJSStackSize))
	}
	env = append(env, gpu.ShellEnv()...)
	policyEnv, err := clipolicy.ShellEnv(afero.NewOsFs())
	if err != nil {
		log.Errorf("CLI policy unreadable, enforcing every shell switch and ignoring its lock settings: %v", err)
	}
	env = append(env, policyEnv...)
	// systemd user services miss the login shell PATH, so tools in ~/.local/bin
	// (herdr, pip/cargo installs) would be invisible to the shell and its children.
	for _, entry := range utils.EnvWithUserBinPath(nil) {
		if strings.HasPrefix(entry, "PATH=") {
			env = append(env, entry)
		}
	}
	return env
}
