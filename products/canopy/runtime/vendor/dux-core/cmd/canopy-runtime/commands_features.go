//go:build !distro_binary

package main

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"xytro.site/canopy/runtime/core/internal/distros"
	"xytro.site/canopy/runtime/core/internal/errdefs"
	"xytro.site/canopy/runtime/core/internal/log"
	"xytro.site/canopy/runtime/core/internal/privesc"
	"xytro.site/canopy/runtime/core/internal/server/sysupdate"
	"xytro.site/canopy/runtime/core/internal/utils"
	"xytro.site/canopy/runtime/core/internal/version"
	"github.com/spf13/cobra"
)

var updateCmd = &cobra.Command{
	Use:     "update",
	Short:   "Update Canopy to the latest version",
	Long:    "Update Canopy to the latest version using the appropriate package manager for your distribution",
	PreRunE: shellApp.ResolveConfig,
	Run: func(cmd *cobra.Command, args []string) {
		runUpdate()
	},
}

var updateCheckCmd = &cobra.Command{
	Use:   "check",
	Short: "Check if updates are available for Canopy",
	Long:  "Check for available updates without performing the actual update",
	Run: func(cmd *cobra.Command, args []string) {
		runUpdateCheck()
	},
}

func runUpdateCheck() {
	fmt.Println("Checking for Canopy updates...")
	fmt.Println()

	shell := sysupdate.ProbeShell(context.Background(), Version)
	switch shell.InstallMethod {
	case sysupdate.InstallPacman, sysupdate.InstallRPM, sysupdate.InstallDpkg, sysupdate.InstallXbps:
		fmt.Printf("Installed as package %s (%s); update it with your package manager.\n", shell.PackageName, shell.InstallMethod)
		os.Exit(0)
	case sysupdate.InstallNix:
		fmt.Println("Managed by Nix; update through your flake or channel.")
		os.Exit(0)
	}

	versionInfo, err := version.GetDMSVersionInfo()
	if err != nil {
		log.Fatalf("Error checking for updates: %v", err)
	}

	fmt.Printf("Current version: %s\n", versionInfo.Current)
	fmt.Printf("Latest version:  %s\n", versionInfo.Latest)
	fmt.Println()

	if versionInfo.HasUpdate {
		fmt.Println("✓ Update available!")
		fmt.Println()
		fmt.Println("Run 'canopy update' to install the latest version.")
		os.Exit(0)
	} else {
		fmt.Println("✓ You are running the latest version.")
		os.Exit(0)
	}
}

// Canopy has exactly one update path, and it is its own payload.
//
// Everything this replaced was written for a different install model: a gzipped CLI
// downloaded from another project's releases, and a git clone of another project's
// shell written into ~/.config/quickshell. Installing that would have replaced this
// desktop with the one it forked.
func updateThroughPayload() error {
	return fmt.Errorf("Canopy updates through its release payload: run `canopy-update apply`, or update the package with your package manager")
}

func runUpdate() {
	osInfo, err := distros.GetOSInfo()
	if err != nil {
		log.Fatalf("Error detecting OS: %v", err)
	}

	if osInfo.Immutable {
		log.Fatalf("%s is an image-based system (%s). Canopy lives in the read-only image; update it with 'canopy system update' or your image tooling (rpm-ostree, bootc, transactional-update).", osInfo.PrettyName, osInfo.ImmutableReason)
	}

	config, exists := distros.Registry[osInfo.Distribution.ID]
	if !exists {
		log.Fatalf("Unsupported distribution: %s", osInfo.Distribution.ID)
	}

	var updateErr error
	switch config.Family {
	case distros.FamilyArch:
		updateErr = updateArchLinux()
	case distros.FamilySUSE:
		updateErr = updateThroughPayload()
	default:
		updateErr = updateThroughPayload()
	}

	if updateErr != nil {
		if errors.Is(updateErr, errdefs.ErrUpdateCancelled) {
			log.Info("Update cancelled.")
			return
		}
		if errors.Is(updateErr, errdefs.ErrNoUpdateNeeded) {
			return
		}
		log.Fatalf("Error updating Canopy: %v", updateErr)
	}

	log.Info("Update complete! Restarting Canopy...")
	shellApp.Restart()
}

func updateArchLinux() error {
	homeDir, err := os.UserHomeDir()
	if err == nil {
		dmsPath := filepath.Join(homeDir, ".config", "quickshell", utils.ProductDir)
		if _, err := os.Stat(dmsPath); err == nil {
			return updateThroughPayload()
		}
	}

	var packageName string
	var isAUR bool
	// Canopy's own packages. These used to be the upstream project's names, so an
	// installed Canopy was never found and every update fell through to the git path -
	// which cloned the upstream shell over this one.
	if isArchPackageInstalled("canopy-git") {
		packageName = "canopy-git"
		isAUR = true
	} else if isArchPackageInstalled("canopy") {
		packageName = "canopy"
	} else {
		fmt.Println("Info: No canopy package found; this install came from a release payload.")
		fmt.Println("Info: run `canopy-update apply` to update it.")
		return errdefs.ErrNoUpdateNeeded
	}

	if !isAUR {
		fmt.Printf("This will update %s using pacman.\n", packageName)
		if !confirmUpdate() {
			return errdefs.ErrUpdateCancelled
		}

		fmt.Printf("\nRunning: pacman -S %s\n", packageName)
		if err := privesc.Run(context.Background(), "", "pacman", "-S", "--noconfirm", packageName); err != nil {
			fmt.Printf("Error: Failed to update using pacman: %v\n", err)
			return err
		}

		fmt.Println("Canopy updated successfully")
		return nil
	}

	var helper string
	var updateCmd *exec.Cmd

	if utils.CommandExists("yay") {
		helper = "yay"
		updateCmd = exec.Command("yay", "-S", packageName)
	} else if utils.CommandExists("paru") {
		helper = "paru"
		updateCmd = exec.Command("paru", "-S", packageName)
	} else {
		fmt.Println("Error: Neither yay nor paru found - please install an AUR helper")
		fmt.Println("Info: Falling back to git-based update method...")
		return updateThroughPayload()
	}

	fmt.Printf("This will update Canopy using %s.\n", helper)
	if !confirmUpdate() {
		return errdefs.ErrUpdateCancelled
	}

	fmt.Printf("\nRunning: %s -S %s\n", helper, packageName)
	updateCmd.Stdout = os.Stdout
	updateCmd.Stderr = os.Stderr
	err = updateCmd.Run()
	if err != nil {
		fmt.Printf("Error: Failed to update using %s: %v\n", helper, err)
	}

	fmt.Println("Canopy updated successfully")
	return nil
}

func confirmUpdate() bool {
	fmt.Print("Do you want to proceed with the update? (y/N): ")
	reader := bufio.NewReader(os.Stdin)
	response, err := reader.ReadString('\n')
	if err != nil {
		fmt.Printf("Error reading input: %v\n", err)
		return false
	}
	response = strings.TrimSpace(strings.ToLower(response))
	return response == "y" || response == "yes"
}
