// Command canopy-runtime is the Canopy shell's backend.
//
// The Shade shell (products/canopy/shade/quickshell) is QML: it draws, but it
// does not own any state. Theme automation, gamma, network, portals, session and
// wallpapers are all fetched from a daemon over a Unix socket, whose path the
// shell reads from $DMS_SOCKET.
//
// This program is that daemon, made ours. The wire format is the one the QML
// already speaks, so the shell does not have to change:
//
//	{"id": <any>, "method": "theme.auto.getState", "params": {...}}
//	{"id": <any>, "result": {...}}          on success
//	{"id": <any>, "error": "..."}           on failure
//
// One JSON object per line, one response per request.
//
// See CONTRACT.md for the method inventory the shell asks for, and how much of
// it is implemented so far.
package main

import (
	"bufio"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"os"
	"path/filepath"
	"strings"
)

const version = "0.1.0"

// request mirrors one line of the shell's protocol.
type request struct {
	ID     json.RawMessage `json:"id"`
	Method string          `json:"method"`
	Params json.RawMessage `json:"params,omitempty"`
}

// response is written back with the request's own id, unchanged.
type response struct {
	ID     json.RawMessage `json:"id"`
	Result any             `json:"result,omitempty"`
	Error  string          `json:"error,omitempty"`
}

// handler answers one method.
type handler func(params json.RawMessage) (any, error)

// registry is the method surface. Everything the shell calls has to appear here
// eventually; until it does it gets an explicit "unknown method" answer instead
// of a hang, which makes a missing piece visible in the shell's log.
type registry map[string]handler

func newRegistry() registry {
	r := registry{}

	r["runtime.ping"] = func(json.RawMessage) (any, error) {
		return map[string]any{"pong": true, "version": version}, nil
	}
	r["runtime.version"] = func(json.RawMessage) (any, error) {
		return map[string]any{"version": version}, nil
	}

	return r
}

// dispatch runs one request. Unknown methods are an error, never a panic: the
// shell logs the message and carries on, which is how the port gets finished
// piece by piece instead of all at once.
func (r registry) dispatch(line []byte) (resp response) {
	var req request
	if err := json.Unmarshal(line, &req); err != nil {
		return response{Error: "bad json: " + err.Error()}
	}
	if req.Method == "" {
		return response{ID: req.ID, Error: "missing method"}
	}
	h, ok := r[req.Method]
	if !ok {
		return response{ID: req.ID, Error: "unknown method: " + req.Method}
	}
	// A handler panic must not take the shell down with it.
	defer func() {
		if rec := recover(); rec != nil {
			log.Printf("handler %s panicked: %v", req.Method, rec)
			resp = response{ID: req.ID, Error: "internal error in " + req.Method}
		}
	}()
	res, err := h(req.Params)
	if err != nil {
		return response{ID: req.ID, Error: err.Error()}
	}
	return response{ID: req.ID, Result: res}
}

// serve reads requests from in and writes answers to out until in is empty.
func serve(r registry, in io.Reader, out io.Writer) error {
	scanner := bufio.NewScanner(in)
	scanner.Buffer(make([]byte, 0, 64*1024), 8*1024*1024)
	enc := json.NewEncoder(out)

	for scanner.Scan() {
		line := scanner.Bytes()
		if len(strings.TrimSpace(string(line))) == 0 {
			continue
		}
		if err := enc.Encode(r.dispatch(line)); err != nil {
			return err
		}
	}
	return scanner.Err()
}

// serveConn reads requests until the client goes away.
func serveConn(r registry, conn net.Conn) {
	defer conn.Close()
	if err := serve(r, conn, conn); err != nil {
		log.Printf("client: %v", err)
	}
}

// socketPath picks the path the shell will be pointed at.
func socketPath(flagValue string) string {
	if flagValue != "" {
		return flagValue
	}
	if p := os.Getenv("CANOPY_RUNTIME_SOCKET"); p != "" {
		return p
	}
	dir := os.Getenv("XDG_RUNTIME_DIR")
	if dir == "" {
		dir = os.TempDir()
	}
	return filepath.Join(dir, fmt.Sprintf("canopy-runtime-%d.sock", os.Getuid()))
}

func main() {
	var (
		showVersion = flag.Bool("version", false, "print the version and exit")
		sockFlag    = flag.String("socket", "", "Unix socket to listen on (default: $CANOPY_RUNTIME_SOCKET or $XDG_RUNTIME_DIR/canopy-runtime-<uid>.sock)")
		once        = flag.Bool("once", false, "answer requests from stdin, then exit (for tests)")
	)
	flag.Parse()

	if *showVersion {
		fmt.Printf("canopy-runtime %s\n", version)
		return
	}

	reg := newRegistry()

	if *once {
		if err := serve(reg, os.Stdin, os.Stdout); err != nil {
			log.Fatalf("serve: %v", err)
		}
		return
	}

	path := socketPath(*sockFlag)
	if len(path) > 100 {
		log.Fatalf("socket path too long for a Unix socket (%d bytes): %s", len(path), path)
	}
	// A stale socket from a crashed run would make Listen fail; it is ours to
	// remove because the path is per-user and derived, never configured.
	_ = os.Remove(path)

	ln, err := net.Listen("unix", path)
	if err != nil {
		log.Fatalf("listen %s: %v", path, err)
	}
	defer os.Remove(path)
	log.Printf("canopy-runtime %s listening on %s", version, path)

	for {
		conn, err := ln.Accept()
		if err != nil {
			log.Printf("accept: %v", err)
			continue
		}
		go serveConn(reg, conn)
	}
}
