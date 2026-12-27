package providers

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"

	"xytro.site/canopy/runtime/core/internal/keybinds"
)

// Mahogany (canopywc) keybinds.
//
// The compositor reads its binds from the [keybinds] table of
// ~/.config/canopywc/config.toml. A chord's value is either a bare action
// string or an inline table carrying the action plus its options:
//
//	"Mod+Return" = "spawn kitty"
//	"Mod+Q" = { action = "window-close", repeat = false }
//
// There is no description field in the compositor's schema, so the editor's
// description rides in a comment on the line above the bind, the same way the
// Mango provider does it.
//
// Writes go to config.toml itself rather than to a fragment. The compositor
// merges includes first and the root file last, so a bind in canopy/binds.toml
// would be overwritten by the same chord in config.toml - which is where the
// seeded defaults live. Editing the table in place is the only thing that
// actually changes what the compositor does.

type CanopyWCProvider struct {
	configPath string
}

func NewCanopyWCProvider(configPath string) *CanopyWCProvider {
	if configPath == "" {
		configPath = filepath.Join(canopyWCConfigDir(), "config.toml")
	}
	return &CanopyWCProvider{configPath: configPath}
}

// canopyWCConfigDir is the compositor's config directory for the running
// product. Canopy and Canopy-Go share the compositor but not its config, so the
// suffix follows CANOPY_PRODUCT the same way the compositor's own resolver does.
func canopyWCConfigDir() string {
	name := "canopywc"
	if os.Getenv("CANOPY_PRODUCT") == "canopy-go" {
		name = "canopywc-go"
	}
	if xdg := os.Getenv("XDG_CONFIG_HOME"); xdg != "" {
		return filepath.Join(xdg, name)
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return name
	}
	return filepath.Join(home, ".config", name)
}

func (c *CanopyWCProvider) Name() string { return "canopywc" }

func (c *CanopyWCProvider) ModKey() keybinds.ModKey { return keybinds.DefaultModKey() }

func (c *CanopyWCProvider) GetOverridePath() string { return c.configPath }

// canopyWCBind is one parsed [keybinds] entry.
type canopyWCBind struct {
	Chord       string
	Action      string
	Description string
	Repeat      bool
	AllowLocked bool
	CooldownMs  int
	// Raw is the value as written, so a bind the editor does not model keeps
	// whatever options it had.
	Raw string
}

func (c *CanopyWCProvider) GetCheatSheet() (*keybinds.CheatSheet, error) {
	binds, err := c.readBinds()
	if err != nil {
		return nil, err
	}

	categorized := make(map[string][]keybinds.Keybind)
	for _, bind := range binds {
		category := canopyWCCategory(bind.Action)
		kb := keybinds.Keybind{
			Key:             bind.Chord,
			Description:     bind.Description,
			Action:          bind.Action,
			AllowWhenLocked: bind.AllowLocked,
			CooldownMs:      bind.CooldownMs,
		}
		if !bind.Repeat {
			repeat := false
			kb.Repeat = &repeat
		}
		categorized[category] = append(categorized[category], kb)
	}
	for category := range categorized {
		sort.SliceStable(categorized[category], func(i, j int) bool {
			return categorized[category][i].Key < categorized[category][j].Key
		})
	}

	sheet := &keybinds.CheatSheet{
		Title:            "Mahogany Keybinds",
		Provider:         c.Name(),
		Binds:            categorized,
		DMSBindsIncluded: true,
	}
	sheet.SetMod(c.ModKey())
	return sheet, nil
}

func canopyWCCategory(action string) string {
	base, _, _ := strings.Cut(strings.TrimSpace(action), " ")
	switch {
	case base == "spawn" || base == "spawn_shell" || base == "exec":
		return "Execute"
	case strings.HasPrefix(base, "workspace-"):
		return "Workspace"
	case strings.HasPrefix(base, "window-"):
		return "Window"
	case strings.HasPrefix(base, "overview-"):
		return "Overview"
	case strings.HasPrefix(base, "scratchpad-"):
		return "Scratchpad"
	case strings.HasPrefix(base, "output-"):
		return "Monitor"
	case strings.HasPrefix(base, "layout-"), strings.HasPrefix(base, "column-"):
		return "Layout"
	case strings.HasPrefix(base, "effect-"):
		return "Effects"
	case strings.HasPrefix(base, "screencast-"):
		return "Screenshot"
	case strings.HasPrefix(base, "session-"), strings.HasPrefix(base, "config-"),
		strings.HasPrefix(base, "dpms-"), strings.HasPrefix(base, "cursor-"),
		strings.HasPrefix(base, "keyboard-"), strings.HasPrefix(base, "cheatsheet-"),
		strings.HasPrefix(base, "shortcuts-"):
		return "System"
	default:
		return "Other"
	}
}

// ---------------------------------------------------------------- reading --

func (c *CanopyWCProvider) readBinds() ([]canopyWCBind, error) {
	data, err := os.ReadFile(c.configPath)
	if err != nil {
		if os.IsNotExist(err) {
			return nil, nil
		}
		return nil, fmt.Errorf("failed to read %s: %w", c.configPath, err)
	}
	return parseCanopyWCBinds(string(data)), nil
}

// parseCanopyWCBinds walks the [keybinds] table only. Everything before it and
// every other table is ignored, so the rest of the compositor config is free to
// look however it wants.
func parseCanopyWCBinds(text string) []canopyWCBind {
	var binds []canopyWCBind
	lines := strings.Split(text, "\n")
	inKeybinds := false
	pendingDesc := ""
	pendingChord := ""
	pendingValue := ""

	flush := func() {
		if pendingChord == "" {
			return
		}
		chord, value := pendingChord, pendingValue
		pendingChord, pendingValue = "", ""
		bind, ok := canopyWCBindFromValue(chord, value)
		if !ok {
			return
		}
		bind.Description = pendingDesc
		pendingDesc = ""
		binds = append(binds, bind)
	}

	for _, raw := range lines {
		trimmed := strings.TrimSpace(raw)
		if trimmed == "" {
			continue
		}
		if strings.HasPrefix(trimmed, "#") {
			if pendingChord == "" {
				pendingDesc = strings.TrimSpace(strings.TrimPrefix(trimmed, "#"))
			}
			continue
		}
		if strings.HasPrefix(trimmed, "[") {
			flush()
			inKeybinds = strings.EqualFold(strings.ReplaceAll(trimmed, " ", ""), "[keybinds]")
			continue
		}
		if !inKeybinds {
			continue
		}

		if pendingChord == "" {
			chord, value, ok := splitCanopyWCEntry(trimmed)
			if !ok {
				continue
			}
			pendingChord, pendingValue = chord, value
		} else {
			pendingValue += " " + trimmed
		}

		// An inline table may span lines; keep collecting until the braces balance.
		if strings.HasPrefix(strings.TrimSpace(pendingValue), "{") &&
			strings.Count(pendingValue, "{") > strings.Count(pendingValue, "}") {
			continue
		}
		flush()
	}
	flush()
	return binds
}

// splitCanopyWCEntry splits `"Mod+Q" = { ... }` into its chord and value.
func splitCanopyWCEntry(line string) (chord, value string, ok bool) {
	index := strings.Index(line, "=")
	if index < 0 {
		return "", "", false
	}
	left := strings.TrimSpace(line[:index])
	right := strings.TrimSpace(line[index+1:])
	if left == "" || right == "" {
		return "", "", false
	}
	// A bare word on the left is a field of an inline table, not a chord.
	if !strings.HasPrefix(left, "\"") && !strings.HasPrefix(left, "'") {
		switch left {
		case "action", "repeat", "allow_when_locked", "allow_when_inhibited", "cooldown_ms", "submap":
			return "", "", false
		}
	}
	return unquoteCanopyWC(left), right, true
}

func unquoteCanopyWC(value string) string {
	if len(value) >= 2 {
		if value[0] == '"' && value[len(value)-1] == '"' {
			if unquoted, err := strconv.Unquote(value); err == nil {
				return unquoted
			}
			return value[1 : len(value)-1]
		}
		if value[0] == '\'' && value[len(value)-1] == '\'' {
			return value[1 : len(value)-1]
		}
	}
	return value
}

func canopyWCBindFromValue(chord, value string) (canopyWCBind, bool) {
	bind := canopyWCBind{Chord: chord, Repeat: true, Raw: value}
	trimmed := strings.TrimSpace(value)

	if strings.HasPrefix(trimmed, "{") {
		action, ok := canopyWCInlineString(trimmed, "action")
		if !ok {
			return bind, false
		}
		bind.Action = action
		if repeat, ok := canopyWCInlineBool(trimmed, "repeat"); ok {
			bind.Repeat = repeat
		}
		if locked, ok := canopyWCInlineBool(trimmed, "allow_when_locked"); ok {
			bind.AllowLocked = locked
		}
		if cooldown, ok := canopyWCInlineInt(trimmed, "cooldown_ms"); ok {
			bind.CooldownMs = cooldown
		}
		return bind, true
	}

	action := unquoteCanopyWC(strings.TrimSuffix(trimmed, ","))
	if action == "" {
		return bind, false
	}
	bind.Action = action
	return bind, true
}

func canopyWCInlineString(table, key string) (string, bool) {
	needle := key + " ="
	index := strings.Index(table, needle)
	if index < 0 {
		needle = key + "="
		index = strings.Index(table, needle)
		if index < 0 {
			return "", false
		}
	}
	rest := strings.TrimSpace(table[index+len(needle):])
	if rest == "" {
		return "", false
	}
	if rest[0] == '"' {
		end := 1
		for end < len(rest) {
			if rest[end] == '\\' {
				end += 2
				continue
			}
			if rest[end] == '"' {
				return unquoteCanopyWC(rest[:end+1]), true
			}
			end++
		}
		return "", false
	}
	if rest[0] == '\'' {
		if end := strings.Index(rest[1:], "'"); end >= 0 {
			return rest[1 : end+1], true
		}
	}
	return "", false
}

func canopyWCInlineBool(table, key string) (bool, bool) {
	value, ok := canopyWCInlineRaw(table, key)
	if !ok {
		return false, false
	}
	switch value {
	case "true":
		return true, true
	case "false":
		return false, true
	}
	return false, false
}

func canopyWCInlineInt(table, key string) (int, bool) {
	value, ok := canopyWCInlineRaw(table, key)
	if !ok {
		return 0, false
	}
	parsed, err := strconv.Atoi(value)
	if err != nil {
		return 0, false
	}
	return parsed, true
}

func canopyWCInlineRaw(table, key string) (string, bool) {
	index := strings.Index(table, key)
	if index < 0 {
		return "", false
	}
	rest := table[index+len(key):]
	rest = strings.TrimLeft(rest, " \t")
	if !strings.HasPrefix(rest, "=") {
		return "", false
	}
	rest = strings.TrimSpace(rest[1:])
	end := strings.IndexAny(rest, ",}")
	if end < 0 {
		end = len(rest)
	}
	return strings.TrimSpace(rest[:end]), true
}

// ---------------------------------------------------------------- writing --

func (c *CanopyWCProvider) SetBind(key, action, description string, options map[string]any) error {
	if strings.TrimSpace(key) == "" {
		return fmt.Errorf("key cannot be empty")
	}
	if strings.TrimSpace(action) == "" {
		return fmt.Errorf("action cannot be empty")
	}

	repeat := true
	allowLocked := false
	cooldown := 0
	if options != nil {
		if value, ok := options["repeat"].(bool); ok {
			repeat = value
		}
		if value, ok := options["allow-when-locked"].(bool); ok {
			allowLocked = value
		}
		if value, ok := options["cooldown-ms"].(int); ok {
			cooldown = value
		}
	}

	entry := canopyWCBind{
		Chord:       key,
		Action:      action,
		Description: description,
		Repeat:      repeat,
		AllowLocked: allowLocked,
		CooldownMs:  cooldown,
	}
	return c.writeBind(entry)
}

func (c *CanopyWCProvider) RemoveBind(key string) error {
	return c.removeBind(key)
}

func (c *CanopyWCProvider) ResetBind(key string) error {
	return c.removeBind(key)
}

func (c *CanopyWCProvider) removeBind(key string) error {
	data, err := os.ReadFile(c.configPath)
	if err != nil {
		if os.IsNotExist(err) {
			return nil
		}
		return err
	}
	lines := strings.Split(string(data), "\n")
	start, end, ok := canopyWCKeybindsBounds(lines)
	if !ok {
		return nil
	}

	out := make([]string, 0, len(lines))
	out = append(out, lines[:start]...)
	skipContinuation := false
	for i := start; i < end; i++ {
		line := lines[i]
		trimmed := strings.TrimSpace(line)
		if skipContinuation {
			if strings.Count(trimmed, "{") <= strings.Count(trimmed, "}") {
				skipContinuation = false
			}
			continue
		}
		if chord, value, ok := splitCanopyWCEntry(trimmed); ok && chord == key {
			if strings.HasPrefix(strings.TrimSpace(value), "{") &&
				strings.Count(value, "{") > strings.Count(value, "}") {
				skipContinuation = true
			}
			// Drop the description comment that belongs to this bind.
			if len(out) > 0 && strings.HasPrefix(strings.TrimSpace(out[len(out)-1]), "#") {
				out = out[:len(out)-1]
			}
			continue
		}
		out = append(out, line)
	}
	out = append(out, lines[end:]...)
	return os.WriteFile(c.configPath, []byte(strings.Join(out, "\n")), 0o644)
}

func (c *CanopyWCProvider) writeBind(entry canopyWCBind) error {
	data, err := os.ReadFile(c.configPath)
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	lines := strings.Split(string(data), "\n")

	rendered := canopyWCRenderBind(entry)
	start, end, ok := canopyWCKeybindsBounds(lines)
	if !ok {
		// No [keybinds] table yet: append one.
		if len(lines) > 0 && strings.TrimSpace(lines[len(lines)-1]) != "" {
			lines = append(lines, "")
		}
		lines = append(lines, "[keybinds]")
		lines = append(lines, rendered...)
		return c.writeLines(lines)
	}

	out := make([]string, 0, len(lines)+len(rendered))
	out = append(out, lines[:start]...)
	replaced := false
	skipContinuation := false
	for i := start; i < end; i++ {
		line := lines[i]
		trimmed := strings.TrimSpace(line)
		if skipContinuation {
			if strings.Count(trimmed, "{") <= strings.Count(trimmed, "}") {
				skipContinuation = false
			}
			continue
		}
		if chord, value, ok := splitCanopyWCEntry(trimmed); ok && chord == entry.Chord {
			if strings.HasPrefix(strings.TrimSpace(value), "{") &&
				strings.Count(value, "{") > strings.Count(value, "}") {
				skipContinuation = true
			}
			if len(out) > 0 && strings.HasPrefix(strings.TrimSpace(out[len(out)-1]), "#") {
				out = out[:len(out)-1]
			}
			if !replaced {
				out = append(out, rendered...)
				replaced = true
			}
			continue
		}
		out = append(out, line)
	}
	if !replaced {
		// Insert before the blank lines that trail the table.
		insert := len(out)
		for insert > start && strings.TrimSpace(out[insert-1]) == "" {
			insert--
		}
		tail := append([]string{}, out[insert:]...)
		out = append(out[:insert], rendered...)
		out = append(out, tail...)
	}
	out = append(out, lines[end:]...)
	return c.writeLines(out)
}

func (c *CanopyWCProvider) writeLines(lines []string) error {
	if err := os.MkdirAll(filepath.Dir(c.configPath), 0o755); err != nil {
		return err
	}
	return os.WriteFile(c.configPath, []byte(strings.Join(lines, "\n")), 0o644)
}

func canopyWCRenderBind(entry canopyWCBind) []string {
	var out []string
	if entry.Description != "" {
		out = append(out, "# "+entry.Description)
	}
	fields := []string{fmt.Sprintf("action = %s", canopyWCQuote(entry.Action))}
	if !entry.Repeat {
		fields = append(fields, "repeat = false")
	}
	if entry.AllowLocked {
		fields = append(fields, "allow_when_locked = true")
	}
	if entry.CooldownMs > 0 {
		fields = append(fields, fmt.Sprintf("cooldown_ms = %d", entry.CooldownMs))
	}
	out = append(out, fmt.Sprintf("%s = { %s }", canopyWCQuote(entry.Chord), strings.Join(fields, ", ")))
	return out
}

func canopyWCQuote(value string) string {
	escaped := strings.ReplaceAll(value, "\\", "\\\\")
	escaped = strings.ReplaceAll(escaped, "\"", "\\\"")
	return "\"" + escaped + "\""
}

// canopyWCKeybindsBounds returns the line range of the [keybinds] table body.
func canopyWCKeybindsBounds(lines []string) (start, end int, ok bool) {
	start = -1
	for index, line := range lines {
		trimmed := strings.TrimSpace(line)
		if !strings.HasPrefix(trimmed, "[") || !strings.HasSuffix(trimmed, "]") {
			continue
		}
		name := strings.ReplaceAll(trimmed, " ", "")
		if start >= 0 {
			return start, index, true
		}
		if strings.EqualFold(name, "[keybinds]") {
			start = index + 1
		}
	}
	if start < 0 {
		return 0, 0, false
	}
	return start, len(lines), true
}
