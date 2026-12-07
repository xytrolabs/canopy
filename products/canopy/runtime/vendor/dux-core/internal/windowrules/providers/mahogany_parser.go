package providers

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"

	"github.com/duxlabs-dev/dux-shell/core/internal/utils"
	"github.com/duxlabs-dev/dux-shell/core/internal/windowrules"
)

// Mahogany (canopywc) window rules.
//
// The compositor reads `[[window_rule]]` array-of-tables entries from its TOML
// config, and the shell writes them into the fragment the seeded config pulls in
// through [include.optional] - the same arrangement the input and cursor pages
// use. That means this file is Canopy-managed: it is rewritten whole on every
// save, and anything the editor does not model is carried through verbatim so a
// hand-written key is never silently dropped.
//
// Metadata rides in a comment above each rule, exactly like the Mango provider:
//
//	# @id=wr_123 @name=Terminal
//	[[window_rule]]
//	match.app_id = "foot"
//	default_floating = true

const mahoganyFragmentName = "windowrules.toml"

// Keys the editor models. Everything else on a rule is preserved.
var mahoganyModeledKeys = map[string]bool{
	"match.app_id": true, "match.title": true, "match.is_floating": true, "match.is_dialog": true,
	"match.at_startup": true, "match.xdg_tag": true, "match.content_type": true,
	"match.is_pinned": true, "match.is_focused": true, "match.is_alone": true,
	"match.is_only_window": true, "match.is_maximized_to_edges": true, "match.is_scratchpad": true,
	"match.is_cast_target": true,
	"default_floating": true, "default_maximize": true, "default_maximize_to_edges": true,
	"default_fullscreen": true, "default_focused": true, "default_pinned": true,
	"default_workspace": true, "default_output": true, "default_column_display": true,
	"opacity": true, "shadow": true, "blur": true, "blur_ignore_alpha": true,
	"blur_optimized": true, "blur_popups": true,
	"border_width": true, "outer_border_width": true, "corner_radius": true,
	"border_color_focused": true, "border_color_unfocused": true, "border_color_outer": true,
	"title_bar": true, "title_bar_buttons": true,
	"vrr": true, "tearing": true, "hdr": true,
	"focus_on_activate": true, "confine_pointer": true, "allow_shortcuts_inhibit": true,
	"attach_to_parent": true, "background_render": true, "block_capture": true,
}

// MahoganyConfigDir is the compositor's config directory for the running product.
// Canopy and Canopy-Go share the compositor but not its config, so the suffix
// follows CANOPY_PRODUCT the same way the compositor's own resolver does.
func MahoganyConfigDir() string {
	name := "canopywc"
	if os.Getenv("CANOPY_PRODUCT") == "canopy-go" {
		name = "canopywc-go"
	}
	return filepath.Join(utils.XDGConfigHome(), name)
}

func mahoganyOverridePath(configDir string) string {
	return filepath.Join(configDir, utils.ProductDir, mahoganyFragmentName)
}

// mahoganyRule is one parsed [[window_rule]] block.
type mahoganyRule struct {
	ID     string
	Name   string
	Values map[string]string // rendered TOML values, keyed by dotted key
	Extra  [][2]string       // keys the editor does not model, in file order
}

type MahoganyRulesParseResult struct {
	Rules     []mahoganyRule
	Included  bool
	Exists    bool
	StatusMsg string
}

// ParseMahoganyWindowRules reads the Canopy-managed fragment. It deliberately
// parses only the subset this provider writes: the file is ours, and a full TOML
// parser would be a dependency the runtime does not otherwise need.
func ParseMahoganyWindowRules(configDir string) (*MahoganyRulesParseResult, error) {
	overridePath := mahoganyOverridePath(configDir)
	result := &MahoganyRulesParseResult{
		Exists:   fileExists(overridePath),
		Included: mahoganyFragmentIncluded(configDir),
	}

	data, err := os.ReadFile(overridePath)
	if err != nil {
		if os.IsNotExist(err) {
			result.StatusMsg = "No Canopy-managed Mahogany window rules yet"
			return result, nil
		}
		return nil, err
	}

	var current *mahoganyRule
	var pendingID, pendingName string
	flush := func() {
		if current != nil {
			result.Rules = append(result.Rules, *current)
			current = nil
		}
	}

	for line := range strings.SplitSeq(string(data), "\n") {
		trimmed := strings.TrimSpace(line)
		switch {
		case trimmed == "":
			continue
		case strings.HasPrefix(trimmed, "#"):
			if id, name, ok := parseMahoganyMeta(trimmed); ok {
				pendingID, pendingName = id, name
			}
			continue
		case trimmed == "[[window_rule]]":
			flush()
			current = &mahoganyRule{
				ID:     pendingID,
				Name:   pendingName,
				Values: map[string]string{},
			}
			pendingID, pendingName = "", ""
			continue
		}
		if current == nil {
			continue
		}
		key, value, ok := strings.Cut(trimmed, "=")
		if !ok {
			continue
		}
		key = strings.TrimSpace(key)
		value = strings.TrimSpace(value)
		if key == "" {
			continue
		}
		if mahoganyModeledKeys[key] {
			current.Values[key] = value
		} else {
			current.Extra = append(current.Extra, [2]string{key, value})
		}
	}
	flush()

	if result.Included {
		result.StatusMsg = "Canopy-managed rules are included by the compositor config"
	} else {
		result.StatusMsg = "The compositor config does not include canopy/" + mahoganyFragmentName
	}
	return result, nil
}

func parseMahoganyMeta(line string) (string, string, bool) {
	body := strings.TrimSpace(strings.TrimPrefix(line, "#"))
	if !strings.HasPrefix(body, "@id=") {
		return "", "", false
	}
	body = strings.TrimPrefix(body, "@id=")
	id, rest, _ := strings.Cut(body, " ")
	name := ""
	if after, ok := strings.CutPrefix(strings.TrimSpace(rest), "@name="); ok {
		name = strings.TrimSpace(after)
	}
	return id, name, true
}

// mahoganyFragmentIncluded reports whether the compositor config pulls the
// fragment in. The seeded config ships the table, so this is normally true; it is
// checked rather than assumed because a config seeded before the table existed
// would otherwise report rules as effective when they are not.
func mahoganyFragmentIncluded(configDir string) bool {
	data, err := os.ReadFile(filepath.Join(configDir, "config.toml"))
	if err != nil {
		return false
	}
	return strings.Contains(string(data), mahoganyFragmentName)
}

func mahoganyBool(value string) *bool {
	switch value {
	case "true":
		parsed := true
		return &parsed
	case "false":
		parsed := false
		return &parsed
	}
	return nil
}

func mahoganyString(value string) string {
	if len(value) >= 2 && value[0] == '"' && value[len(value)-1] == '"' {
		if unquoted, err := strconv.Unquote(value); err == nil {
			return unquoted
		}
		return value[1 : len(value)-1]
	}
	return value
}

func mahoganyFloat(value string) *float64 {
	parsed, err := strconv.ParseFloat(value, 64)
	if err != nil {
		return nil
	}
	return &parsed
}

func mahoganyInt(value string) *int {
	parsed, err := strconv.Atoi(value)
	if err != nil {
		return nil
	}
	return &parsed
}

func ConvertMahoganyRulesToWindowRules(rules []mahoganyRule) []windowrules.WindowRule {
	result := make([]windowrules.WindowRule, 0, len(rules))
	for i, mr := range rules {
		v := mr.Values
		id := mr.ID
		if id == "" {
			id = fmt.Sprintf("rule_%d", i)
		}
		actions := windowrules.Actions{
			OpenFloating:         mahoganyBool(v["default_floating"]),
			OpenMaximized:        mahoganyBool(v["default_maximize"]),
			OpenMaximizedToEdges: mahoganyBool(v["default_maximize_to_edges"]),
			OpenFullscreen:       mahoganyBool(v["default_fullscreen"]),
			OpenFocused:          mahoganyBool(v["default_focused"]),
			OpenOnWorkspace:      mahoganyString(v["default_workspace"]),
			OpenOnOutput:         mahoganyString(v["default_output"]),
			DefaultColumnDisplay: mahoganyString(v["default_column_display"]),
			Opacity:              mahoganyFloat(v["opacity"]),
			BackgroundBlur:       mahoganyBool(v["blur"]),
			BackgroundNoise:      mahoganyFloat(v["blur_ignore_alpha"]),
			CornerRadius:         mahoganyInt(v["corner_radius"]),
			BorderColor:          mahoganyString(v["border_color_focused"]),
			FocusOnActivate:      mahoganyBool(v["focus_on_activate"]),
			ConfinePointer:       mahoganyBool(v["confine_pointer"]),
			NoShadow:             mahoganyNegated(v["shadow"]),
			NoBorder:             mahoganyZero(v["border_width"]),
			NoRounding:           mahoganyZero(v["corner_radius"]),
		}
		result = append(result, windowrules.WindowRule{
			ID:      id,
			Name:    mr.Name,
			Enabled: true,
			Source:  "canopy/" + mahoganyFragmentName,
			Actions: actions,
			MatchCriteria: windowrules.MatchCriteria{
				AppID:      mahoganyString(v["match.app_id"]),
				Title:      mahoganyString(v["match.title"]),
				IsFloating: mahoganyBool(v["match.is_floating"]),
				Modal:      mahoganyBool(v["match.is_dialog"]),
				AtStartup:  mahoganyBool(v["match.at_startup"]),
				XdgTag:     mahoganyString(v["match.xdg_tag"]),
				Pinned:     mahoganyBool(v["match.is_pinned"]),
				IsFocused:  mahoganyBool(v["match.is_focused"]),
			},
		})
	}
	return result
}

// mahoganyNegated turns `shadow = false` into the editor's "no shadow" flag.
func mahoganyNegated(value string) *bool {
	if parsed := mahoganyBool(value); parsed != nil {
		negated := !*parsed
		return &negated
	}
	return nil
}

func mahoganyZero(value string) *bool {
	if parsed := mahoganyInt(value); parsed != nil {
		zero := *parsed == 0
		return &zero
	}
	return nil
}

func mahoganyQuote(value string) string {
	return strconv.Quote(value)
}

func mahoganyBoolValue(value *bool) string {
	if *value {
		return "true"
	}
	return "false"
}

// formatMahoganyRule renders one rule as a TOML block, in a stable key order so
// two saves of the same rule produce the same bytes.
func formatMahoganyRule(rule windowrules.WindowRule, extra ...[2]string) []string {
	var lines []string
	add := func(key, value string) {
		if value != "" {
			lines = append(lines, key+" = "+value)
		}
	}
	// A string key is only written when it has a value. `match.title = ""` is not
	// "no title match": the compositor would match every window whose title is
	// empty, which is the opposite of what an unset field means.
	addString := func(key, value string) {
		if value != "" {
			add(key, mahoganyQuote(value))
		}
	}
	addBool := func(key string, value *bool) {
		if value != nil {
			add(key, mahoganyBoolValue(value))
		}
	}

	addString("match.app_id", rule.MatchCriteria.AppID)
	addString("match.title", rule.MatchCriteria.Title)
	addBool("match.is_floating", rule.MatchCriteria.IsFloating)
	addBool("match.is_dialog", rule.MatchCriteria.Modal)
	addBool("match.at_startup", rule.MatchCriteria.AtStartup)
	addString("match.xdg_tag", rule.MatchCriteria.XdgTag)
	addBool("match.is_pinned", rule.MatchCriteria.Pinned)
	addBool("match.is_focused", rule.MatchCriteria.IsFocused)

	addBool("default_floating", rule.Actions.OpenFloating)
	addBool("default_maximize", rule.Actions.OpenMaximized)
	addBool("default_maximize_to_edges", rule.Actions.OpenMaximizedToEdges)
	addBool("default_fullscreen", rule.Actions.OpenFullscreen)
	addBool("default_focused", rule.Actions.OpenFocused)
	addString("default_workspace", rule.Actions.OpenOnWorkspace)
	addString("default_output", rule.Actions.OpenOnOutput)
	addString("default_column_display", rule.Actions.DefaultColumnDisplay)

	if rule.Actions.Opacity != nil {
		add("opacity", strconv.FormatFloat(*rule.Actions.Opacity, 'f', -1, 64))
	}
	if rule.Actions.NoShadow != nil {
		add("shadow", mahoganyBoolValue(boolPtr(!*rule.Actions.NoShadow)))
	}
	addBool("blur", rule.Actions.BackgroundBlur)
	if rule.Actions.BackgroundNoise != nil {
		add("blur_ignore_alpha", strconv.FormatFloat(*rule.Actions.BackgroundNoise, 'f', -1, 64))
	}
	if rule.Actions.NoBorder != nil && *rule.Actions.NoBorder {
		add("border_width", "0")
	}
	if rule.Actions.CornerRadius != nil {
		add("corner_radius", strconv.Itoa(*rule.Actions.CornerRadius))
	} else if rule.Actions.NoRounding != nil && *rule.Actions.NoRounding {
		add("corner_radius", "0")
	}
	addString("border_color_focused", rule.Actions.BorderColor)
	addBool("focus_on_activate", rule.Actions.FocusOnActivate)
	addBool("confine_pointer", rule.Actions.ConfinePointer)
	for _, kv := range extra {
		add(kv[0], kv[1])
	}
	return lines
}

func boolPtr(value bool) *bool { return &value }

type MahoganyWritableProvider struct {
	configDir string
	// Filled by LoadDMSRules so the following write keeps what the editor cannot show.
	extraFields map[string][][2]string
}

func NewMahoganyWritableProvider(configDir string) *MahoganyWritableProvider {
	return &MahoganyWritableProvider{configDir: configDir}
}

func (p *MahoganyWritableProvider) Name() string { return "umbriel" }

func (p *MahoganyWritableProvider) GetOverridePath() string {
	return mahoganyOverridePath(p.configDir)
}

func (p *MahoganyWritableProvider) GetRuleSet() (*windowrules.RuleSet, error) {
	parsed, err := ParseMahoganyWindowRules(p.configDir)
	if err != nil {
		return nil, err
	}
	return &windowrules.RuleSet{
		Title:            "Mahogany Window Rules",
		Provider:         "umbriel",
		Rules:            ConvertMahoganyRulesToWindowRules(parsed.Rules),
		DMSRulesIncluded: parsed.Included,
		DMSStatus: &windowrules.DMSRulesStatus{
			Exists:        parsed.Exists,
			Included:      parsed.Included,
			Effective:     parsed.Included,
			StatusMessage: parsed.StatusMsg,
		},
	}, nil
}

func (p *MahoganyWritableProvider) EnsureWritable() error { return nil }

func (p *MahoganyWritableProvider) SetRule(rule windowrules.WindowRule) error {
	return windowrules.Set(p, rule)
}

func (p *MahoganyWritableProvider) RemoveRule(id string) error {
	return windowrules.Remove(p, id)
}

func (p *MahoganyWritableProvider) ReorderRules(ids []string) error {
	return windowrules.Reorder(p, ids)
}

func (p *MahoganyWritableProvider) LoadDMSRules() ([]windowrules.WindowRule, error) {
	parsed, err := ParseMahoganyWindowRules(p.configDir)
	if err != nil {
		return nil, err
	}
	p.extraFields = map[string][][2]string{}
	for _, rule := range parsed.Rules {
		if len(rule.Extra) > 0 {
			p.extraFields[rule.ID] = rule.Extra
		}
	}
	return ConvertMahoganyRulesToWindowRules(parsed.Rules), nil
}

func (p *MahoganyWritableProvider) WriteDMSRules(rules []windowrules.WindowRule) error {
	overridePath := p.GetOverridePath()
	if err := os.MkdirAll(filepath.Dir(overridePath), 0o755); err != nil {
		return err
	}

	var sb strings.Builder
	sb.WriteString("# Written by Canopy from the window rules page. Edits here are overwritten.\n")
	sb.WriteString("# The compositor config pulls this file in through [include.optional].\n\n")
	for i, rule := range rules {
		id := rule.ID
		if id == "" {
			id = fmt.Sprintf("rule_%d", i)
		}
		fmt.Fprintf(&sb, "# @id=%s @name=%s\n", id, rule.Name)
		sb.WriteString("[[window_rule]]\n")
		for _, line := range formatMahoganyRule(rule, p.extraFields[rule.ID]...) {
			sb.WriteString(line)
			sb.WriteString("\n")
		}
		sb.WriteString("\n")
	}

	return os.WriteFile(overridePath, []byte(sb.String()), 0o644)
}

// MahoganyRuleKeys lists the keys the editor models, for tests and diagnostics.
func MahoganyRuleKeys() []string {
	keys := make([]string, 0, len(mahoganyModeledKeys))
	for key := range mahoganyModeledKeys {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	return keys
}
