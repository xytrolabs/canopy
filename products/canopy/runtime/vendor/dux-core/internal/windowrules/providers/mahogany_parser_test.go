package providers

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/duxlabs-dev/dux-shell/core/internal/windowrules"
)

func mahoganyTestDir(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "config.toml"), []byte("[include.optional]\nfiles = [\"./canopy/windowrules.toml\"]\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	return dir
}

func TestMahoganyRoundTrip(t *testing.T) {
	dir := mahoganyTestDir(t)
	provider := NewMahoganyWritableProvider(dir)

	floating := true
	rule := windowrules.WindowRule{
		ID:      "wr_1",
		Name:    "Terminal",
		Enabled: true,
		MatchCriteria: windowrules.MatchCriteria{
			AppID: "foot",
			Title: "scratch",
		},
		Actions: windowrules.Actions{
			OpenFloating: &floating,
			Opacity:      func() *float64 { v := 0.9; return &v }(),
		},
	}
	if err := provider.SetRule(rule); err != nil {
		t.Fatalf("SetRule: %v", err)
	}

	data, err := os.ReadFile(provider.GetOverridePath())
	if err != nil {
		t.Fatal(err)
	}
	text := string(data)
	for _, want := range []string{
		"# @id=wr_1 @name=Terminal",
		"[[window_rule]]",
		`match.app_id = "foot"`,
		`match.title = "scratch"`,
		"default_floating = true",
		"opacity = 0.9",
	} {
		if !strings.Contains(text, want) {
			t.Errorf("written file is missing %q:\n%s", want, text)
		}
	}

	set, err := provider.GetRuleSet()
	if err != nil {
		t.Fatalf("GetRuleSet: %v", err)
	}
	if len(set.Rules) != 1 {
		t.Fatalf("expected 1 rule, got %d", len(set.Rules))
	}
	got := set.Rules[0]
	if got.ID != "wr_1" || got.Name != "Terminal" {
		t.Errorf("metadata lost: id=%q name=%q", got.ID, got.Name)
	}
	if got.MatchCriteria.AppID != "foot" || got.MatchCriteria.Title != "scratch" {
		t.Errorf("match lost: %+v", got.MatchCriteria)
	}
	if got.Actions.OpenFloating == nil || !*got.Actions.OpenFloating {
		t.Errorf("default_floating lost")
	}
	if got.Actions.Opacity == nil || *got.Actions.Opacity != 0.9 {
		t.Errorf("opacity lost: %v", got.Actions.Opacity)
	}
	if !set.DMSRulesIncluded {
		t.Errorf("fragment should report as included")
	}
}

func TestMahoganyPreservesUnmodeledKeys(t *testing.T) {
	dir := mahoganyTestDir(t)
	provider := NewMahoganyWritableProvider(dir)
	path := provider.GetOverridePath()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	original := `# @id=wr_1 @name=Editor
[[window_rule]]
match.app_id = "code-oss"
default_floating = true
default_scrolling_extent = 0.6
window_effect = "glow"
`
	if err := os.WriteFile(path, []byte(original), 0o644); err != nil {
		t.Fatal(err)
	}

	// Re-save the rule the editor can see; the two keys it cannot model must survive.
	rules, err := provider.LoadDMSRules()
	if err != nil {
		t.Fatalf("LoadDMSRules: %v", err)
	}
	if len(rules) != 1 {
		t.Fatalf("expected 1 rule, got %d", len(rules))
	}
	if err := provider.WriteDMSRules(rules); err != nil {
		t.Fatalf("WriteDMSRules: %v", err)
	}

	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	text := string(data)
	for _, want := range []string{"default_scrolling_extent = 0.6", `window_effect = "glow"`} {
		if !strings.Contains(text, want) {
			t.Errorf("unmodeled key dropped: %q missing from\n%s", want, text)
		}
	}
}

func TestMahoganyRemoveAndReorder(t *testing.T) {
	dir := mahoganyTestDir(t)
	provider := NewMahoganyWritableProvider(dir)
	floating := true
	for _, id := range []string{"a", "b", "c"} {
		rule := windowrules.WindowRule{
			ID:            id,
			Name:          id,
			Enabled:       true,
			MatchCriteria: windowrules.MatchCriteria{AppID: id},
			Actions:       windowrules.Actions{OpenFloating: &floating},
		}
		if err := provider.SetRule(rule); err != nil {
			t.Fatalf("SetRule %s: %v", id, err)
		}
	}

	if err := provider.RemoveRule("b"); err != nil {
		t.Fatalf("RemoveRule: %v", err)
	}
	if err := provider.ReorderRules([]string{"c", "a"}); err != nil {
		t.Fatalf("ReorderRules: %v", err)
	}

	set, err := provider.GetRuleSet()
	if err != nil {
		t.Fatal(err)
	}
	var ids []string
	for _, rule := range set.Rules {
		ids = append(ids, rule.ID)
	}
	if strings.Join(ids, ",") != "c,a" {
		t.Errorf("expected c,a after remove+reorder, got %v", ids)
	}
}

func TestMahoganyNotIncluded(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "config.toml"), []byte("[general]\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	provider := NewMahoganyWritableProvider(dir)
	set, err := provider.GetRuleSet()
	if err != nil {
		t.Fatal(err)
	}
	if set.DMSRulesIncluded {
		t.Errorf("a config without the include table must not report the fragment as included")
	}
	if set.DMSStatus == nil || set.DMSStatus.Included {
		t.Errorf("status should say not included: %+v", set.DMSStatus)
	}
}
