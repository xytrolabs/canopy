package configfrag

import "testing"

var hyprlandBinds = Messages{
	Missing:     "canopy/binds.lua (or legacy binds.conf) does not exist",
	NotIncluded: "dms binds are not loaded from Hyprland config (require / source)",
	Overridden:  "Some Canopy binds may be overridden by config binds",
	Active:      "Canopy binds are active",
}

var niriBinds = Messages{
	Missing:     "canopy/binds.kdl does not exist",
	NotIncluded: "canopy/binds.kdl is not included in config.kdl",
	Overridden:  "Some Canopy binds may be overridden by config binds",
	Active:      "Canopy binds are active",
}

var mangoBinds = Messages{
	Missing:     "canopy/binds.conf does not exist",
	NotIncluded: "canopy/binds.conf is not sourced in config",
	Overridden:  "Some Canopy binds may be overridden by config binds",
	Active:      "Canopy binds are active",
}

var hyprlandRules = Messages{
	Missing:     "dms window rules fragment (windowrules.lua / windowrules.conf) does not exist",
	NotIncluded: "dms window rules are not loaded (missing require/source for dms/windowrules)",
	Overridden:  "Some Canopy rules may be overridden by config rules",
	Active:      "Canopy window rules are active",
}

var niriRules = Messages{
	Missing:     "canopy/windowrules.kdl does not exist",
	NotIncluded: "canopy/windowrules.kdl is not included in config.kdl",
	Overridden:  "Some Canopy rules may be overridden by config rules",
	Active:      "Canopy window rules are active",
}

var allDomains = map[string]Messages{
	"hyprland binds": hyprlandBinds,
	"niri binds":     niriBinds,
	"mango binds":    mangoBinds,
	"hyprland rules": hyprlandRules,
	"niri rules":     niriRules,
}

func TestMissingFragmentIsNotEffective(t *testing.T) {
	for domain, msgs := range allDomains {
		status := BuildStatus(NewScan(), false, 0, msgs)
		if status.Effective {
			t.Errorf("%s: a missing fragment must not be effective", domain)
		}
		if status.StatusMessage != msgs.Missing {
			t.Errorf("%s: message = %q, want %q", domain, status.StatusMessage, msgs.Missing)
		}
		if status.OverriddenBy != 0 {
			t.Errorf("%s: overriddenBy = %d, want 0", domain, status.OverriddenBy)
		}
	}
}

func TestExistingButNotIncludedIsNotEffective(t *testing.T) {
	for domain, msgs := range allDomains {
		scan := NewScan()
		scan.Count = 2
		status := BuildStatus(scan, true, 0, msgs)
		if status.Effective {
			t.Errorf("%s: an unincluded fragment must not be effective", domain)
		}
		if status.StatusMessage != msgs.NotIncluded {
			t.Errorf("%s: message = %q, want %q", domain, status.StatusMessage, msgs.NotIncluded)
		}
	}
}

func TestIncludedWithEntriesAfterReportsOverride(t *testing.T) {
	for domain, msgs := range allDomains {
		scan := IncludeScan{Count: 3, DMSPosition: 2, DMSSeen: true}
		status := BuildStatus(scan, true, 5, msgs)
		if !status.Effective {
			t.Errorf("%s: an overridden fragment is still effective", domain)
		}
		if status.OverriddenBy != 5 {
			t.Errorf("%s: overriddenBy = %d, want 5", domain, status.OverriddenBy)
		}
		if status.StatusMessage != msgs.Overridden {
			t.Errorf("%s: message = %q, want %q", domain, status.StatusMessage, msgs.Overridden)
		}
	}
}

func TestIncludedWithNothingAfterIsActive(t *testing.T) {
	for domain, msgs := range allDomains {
		scan := IncludeScan{Count: 1, DMSPosition: 1, DMSSeen: true}
		status := BuildStatus(scan, true, 0, msgs)
		if !status.Effective {
			t.Errorf("%s: an included fragment with nothing after it is effective", domain)
		}
		if status.OverriddenBy != 0 {
			t.Errorf("%s: overriddenBy = %d, want 0", domain, status.OverriddenBy)
		}
		if status.StatusMessage != msgs.Active {
			t.Errorf("%s: message = %q, want %q", domain, status.StatusMessage, msgs.Active)
		}
	}
}

func TestScanCarriesThrough(t *testing.T) {
	scan := IncludeScan{Count: 4, DMSPosition: 3, DMSSeen: true}
	status := BuildStatus(scan, true, 0, hyprlandRules)

	if status.TotalIncludes != 4 || status.IncludePosition != 3 {
		t.Errorf("includes = %d/%d, want 3/4", status.IncludePosition, status.TotalIncludes)
	}
	if !status.Included {
		t.Error("CanopySeen must land on Included")
	}
}
