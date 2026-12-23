package main

import (
	"bytes"
	"encoding/json"
	"strings"
	"testing"
)

// TestPingRoundTrip pins the wire format the QML client depends on: one JSON
// object per line in, one per line out, id echoed unchanged.
func TestPingRoundTrip(t *testing.T) {
	in := strings.NewReader(`{"id":7,"method":"runtime.ping"}` + "\n")
	var out bytes.Buffer

	if err := serve(newRegistry(), in, &out); err != nil {
		t.Fatalf("serve: %v", err)
	}

	var got map[string]any
	if err := json.Unmarshal(out.Bytes(), &got); err != nil {
		t.Fatalf("response is not JSON: %v (%q)", err, out.String())
	}
	if got["id"] != float64(7) {
		t.Fatalf("id not echoed: %v", got["id"])
	}
	result, ok := got["result"].(map[string]any)
	if !ok || result["pong"] != true {
		t.Fatalf("unexpected result: %v", got["result"])
	}
}

// TestUnknownMethodIsAnError checks that an unimplemented method answers
// instead of hanging: the shell treats a missing answer as a dead backend.
func TestUnknownMethodIsAnError(t *testing.T) {
	in := strings.NewReader(`{"id":"a","method":"theme.auto.getState"}` + "\n")
	var out bytes.Buffer

	if err := serve(newRegistry(), in, &out); err != nil {
		t.Fatalf("serve: %v", err)
	}

	var got map[string]any
	if err := json.Unmarshal(out.Bytes(), &got); err != nil {
		t.Fatalf("response is not JSON: %v", err)
	}
	msg, _ := got["error"].(string)
	if !strings.Contains(msg, "unknown method") {
		t.Fatalf("want unknown-method error, got %q", msg)
	}
	if _, hasResult := got["result"]; hasResult {
		t.Fatalf("error response must not carry a result")
	}
}

// TestBadJSON keeps a malformed line from killing the server.
func TestBadJSON(t *testing.T) {
	in := strings.NewReader("not json\n" + `{"id":1,"method":"runtime.version"}` + "\n")
	var out bytes.Buffer

	if err := serve(newRegistry(), in, &out); err != nil {
		t.Fatalf("serve: %v", err)
	}
	if n := strings.Count(strings.TrimSpace(out.String()), "\n") + 1; n != 2 {
		t.Fatalf("want two answers, got %d: %q", n, out.String())
	}
}
