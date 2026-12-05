package wlroutput

import (
	"encoding/json"
	"fmt"
	"sync"
	"time"

	"github.com/duxlabs-dev/dux-go/ipc"
	"github.com/duxlabs-dev/dux-shell/core/internal/log"
	"github.com/duxlabs-dev/dux-shell/core/internal/proto/wlr_output_management"
	"github.com/duxlabs-dev/dux-shell/core/internal/server/models"
)

type HeadConfig struct {
	Name       string  `json:"name"`
	Enabled    bool    `json:"enabled"`
	ModeID     *uint32 `json:"modeId,omitempty"`
	CustomMode *struct {
		Width   int32 `json:"width"`
		Height  int32 `json:"height"`
		Refresh int32 `json:"refresh"`
	} `json:"customMode,omitempty"`
	Position     *struct{ X, Y int32 } `json:"position,omitempty"`
	Transform    *int32                `json:"transform,omitempty"`
	Scale        *float64              `json:"scale,omitempty"`
	AdaptiveSync *uint32               `json:"adaptiveSync,omitempty"`
}

type ConfigurationRequest struct {
	Heads []HeadConfig `json:"heads"`
	Test  bool         `json:"test"`
}

// How long a configuration may take before the caller is told it timed out.
// A mode change is a full DRM modeset across every head, so this is generous on
// purpose: reporting a timeout for a change that did apply leaves the shell
// showing the previous mode while the display has already switched.
const configurationTimeout = 10 * time.Second

func HandleRequest(conn *ipc.ConnWriter, req ipc.Request, manager *Manager) {
	if manager == nil {
		conn.RespondError(req.ID, "wlroutput manager not initialized")
		return
	}

	switch req.Method {
	case "wlroutput.getState":
		handleGetState(conn, req, manager)
	case "wlroutput.applyConfiguration":
		handleApplyConfiguration(conn, req, manager, false)
	case "wlroutput.testConfiguration":
		handleApplyConfiguration(conn, req, manager, true)
	case "wlroutput.subscribe":
		handleSubscribe(conn, req, manager)
	default:
		conn.RespondError(req.ID, fmt.Sprintf("unknown method: %s", req.Method))
	}
}

func handleGetState(conn *ipc.ConnWriter, req ipc.Request, manager *Manager) {
	conn.Respond(req.ID, manager.GetState())
}

func handleApplyConfiguration(conn *ipc.ConnWriter, req ipc.Request, manager *Manager, test bool) {
	headsParam, ok := req.Get[any]("heads")
	if !ok {
		conn.RespondError(req.ID, "missing 'heads' parameter")
		return
	}

	headsJSON, err := json.Marshal(headsParam)
	if err != nil {
		conn.RespondError(req.ID, "invalid 'heads' parameter format")
		return
	}

	var heads []HeadConfig
	if err := json.Unmarshal(headsJSON, &heads); err != nil {
		conn.RespondError(req.ID, fmt.Sprintf("invalid heads configuration: %v", err))
		return
	}

	if err := manager.ApplyConfiguration(heads, test); err != nil {
		conn.RespondError(req.ID, err.Error())
		return
	}

	msg := "configuration applied"
	if test {
		msg = "configuration test succeeded"
	}
	conn.Respond(req.ID, models.SuccessResult{Success: true, Message: msg})
}

func handleSubscribe(conn *ipc.ConnWriter, req ipc.Request, manager *Manager) {
	clientID := fmt.Sprintf("client-%p", conn)
	stateChan := manager.Subscribe(clientID)
	defer manager.Unsubscribe(clientID)

	initialState := manager.GetState()
	if err := conn.WriteResponse(ipc.Response[State]{
		ID:     req.ID,
		Result: &initialState,
	}); err != nil {
		return
	}

	for state := range stateChan {
		if err := conn.WriteResponse(ipc.Response[State]{
			Result: &state,
		}); err != nil {
			return
		}
	}
}

func (m *Manager) ApplyConfiguration(heads []HeadConfig, test bool) error {
	if m.manager == nil {
		return fmt.Errorf("output manager not initialized")
	}

	resultChan := make(chan error, 1)

	m.post(func() {
		m.wlMutex.Lock()
		defer m.wlMutex.Unlock()

		config, err := m.manager.CreateConfiguration(m.serial)
		if err != nil {
			resultChan <- fmt.Errorf("failed to create configuration: %w", err)
			return
		}

		// The compositor answers on its own event thread while the timeout fires
		// from a timer goroutine, so the "already answered" flag needs a lock.
		var mu sync.Mutex
		responded := false
		// A configuration that timed out is still owned by the compositor: it will
		// send succeeded/failed/cancelled for it later. Destroying it here made the
		// compositor write to a dead object, which surfaced as a protocol error and
		// as "configuration cancelled (outdated serial)" on the next attempt.
		abandoned := false

		finish := func(err error) bool {
			mu.Lock()
			defer mu.Unlock()
			if responded {
				return false
			}
			responded = true
			if abandoned {
				// Nobody is waiting any more; the reply only releases the object.
				config.Destroy()
				return false
			}
			resultChan <- err
			return true
		}

		config.SetSucceededHandler(func(e wlr_output_management.ZwlrOutputConfigurationV1SucceededEvent) {
			if !finish(nil) {
				return
			}
			log.Info("WlrOutput: configuration succeeded")
			config.Destroy()
		})

		config.SetFailedHandler(func(e wlr_output_management.ZwlrOutputConfigurationV1FailedEvent) {
			if !finish(fmt.Errorf("compositor rejected configuration")) {
				return
			}
			log.Warn("WlrOutput: configuration failed")
			config.Destroy()
		})

		config.SetCancelledHandler(func(e wlr_output_management.ZwlrOutputConfigurationV1CancelledEvent) {
			if !finish(fmt.Errorf("configuration cancelled (outdated serial)")) {
				return
			}
			log.Warn("WlrOutput: configuration cancelled")
			config.Destroy()
		})

		// A mode change is a full DRM modeset: the compositor has to build and
		// commit a new swapchain for every head, which routinely takes longer than
		// a second on a multi-monitor setup. One second reported a timeout for
		// changes that had in fact been applied, and the shell then showed the old
		// mode while the display had already switched.
		time.AfterFunc(configurationTimeout, func() {
			mu.Lock()
			if responded {
				mu.Unlock()
				return
			}
			responded = true
			abandoned = true
			mu.Unlock()
			resultChan <- fmt.Errorf("timeout waiting for configuration response")
		})

		headsByName := make(map[string]*headState)
		m.heads.Range(func(key uint32, head *headState) bool {
			if !head.finished {
				headsByName[head.name] = head
			}
			return true
		})

		// Building the configuration can fail before anything is sent, so it is
		// reported through the same path as a compositor reply: one answer, one
		// destroy, and no second write to resultChan.
		fail := func(err error) {
			mu.Lock()
			if responded {
				mu.Unlock()
				return
			}
			responded = true
			mu.Unlock()
			config.Destroy()
			resultChan <- err
		}

		for _, headCfg := range heads {
			head, exists := headsByName[headCfg.Name]
			if !exists {
				fail(fmt.Errorf("head not found: %s", headCfg.Name))
				return
			}

			if !headCfg.Enabled {
				if err := config.DisableHead(head.handle); err != nil {
					fail(fmt.Errorf("failed to disable head %s: %w", headCfg.Name, err))
					return
				}
				continue
			}

			headConfig, err := config.EnableHead(head.handle)
			if err != nil {
				fail(fmt.Errorf("failed to enable head %s: %w", headCfg.Name, err))
				return
			}

			if headCfg.ModeID != nil {
				mode, exists := m.modes.Load(*headCfg.ModeID)

				if !exists {
					fail(fmt.Errorf("mode not found: %d", *headCfg.ModeID))
					return
				}

				if err := headConfig.SetMode(mode.handle); err != nil {
					fail(fmt.Errorf("failed to set mode for %s: %w", headCfg.Name, err))
					return
				}
			} else if headCfg.CustomMode != nil {
				if err := headConfig.SetCustomMode(
					headCfg.CustomMode.Width,
					headCfg.CustomMode.Height,
					headCfg.CustomMode.Refresh,
				); err != nil {
					fail(fmt.Errorf("failed to set custom mode for %s: %w", headCfg.Name, err))
					return
				}
			}

			if headCfg.Position != nil {
				if err := headConfig.SetPosition(headCfg.Position.X, headCfg.Position.Y); err != nil {
					fail(fmt.Errorf("failed to set position for %s: %w", headCfg.Name, err))
					return
				}
			}

			if headCfg.Transform != nil {
				if err := headConfig.SetTransform(*headCfg.Transform); err != nil {
					fail(fmt.Errorf("failed to set transform for %s: %w", headCfg.Name, err))
					return
				}
			}

			if headCfg.Scale != nil {
				if err := headConfig.SetScale(*headCfg.Scale); err != nil {
					fail(fmt.Errorf("failed to set scale for %s: %w", headCfg.Name, err))
					return
				}
			}

			if headCfg.AdaptiveSync != nil {
				if err := headConfig.SetAdaptiveSync(*headCfg.AdaptiveSync); err != nil {
					fail(fmt.Errorf("failed to set adaptive sync for %s: %w", headCfg.Name, err))
					return
				}
			}
		}

		var applyErr error
		if test {
			applyErr = config.Test()
		} else {
			applyErr = config.Apply()
		}

		if applyErr != nil {
			action := "apply"
			if test {
				action = "test"
			}
			fail(fmt.Errorf("failed to %s configuration: %w", action, applyErr))
			return
		}
	})

	return <-resultChan
}
