package wayland

import (
	"math"
	"testing"

	"github.com/stretchr/testify/assert"
)

func nits(v uint16) float64 { return pqToLight(float64(v)/65535) * 10000 }

func TestHDRRampHalvesLight(t *testing.T) {
	const size = 1024
	full := GenerateHDRRamp(size, neutralTemp, 1)
	half := GenerateHDRRamp(size, neutralTemp, 0.5)
	assert.Zero(t, half.Red[0])
	assert.Equal(t, uint16(65535), full.Red[size-1])
	for i := 1; i < size; i++ {
		assert.InDelta(t, float64(i)/(size-1), float64(full.Green[i])/65535, 1e-4, "full brightness changes nothing")
		assert.GreaterOrEqual(t, half.Red[i], half.Red[i-1])
		if want := nits(full.Red[i]) / 2; want > 0.1 {
			assert.InEpsilon(t, want, nits(half.Red[i]), 0.01, "entry %d", i)
		}
	}
	// normal white
	white := int(math.Round(lightToPQ(203.0/10000) * (size - 1)))
	assert.InDelta(t, 101.5, nits(half.Red[white]), 1)
	brightest := GenerateHDRRamp(size, neutralTemp, hdrLight(100))
	assert.InDelta(t, 426, nits(brightest.Red[white]), 4)
	for i := 1; i < size; i++ {
		assert.GreaterOrEqual(t, brightest.Red[i], brightest.Red[i-1])
	}
}

func TestHDRRampNightLightIsWarm(t *testing.T) {
	ramp := GenerateHDRRamp(1024, 4000, 1)
	assert.Greater(t, ramp.Red[600], ramp.Green[600])
	assert.Greater(t, ramp.Green[600], ramp.Blue[600])
	assert.InDelta(t, math.Pow(calcWhitepoint(4000).g, 2.2), nits(ramp.Green[600])/nits(ramp.Red[600]), 0.02)
}

func TestManager_SetHDRBrightness(t *testing.T) {
	t.Setenv("XDG_CONFIG_HOME", t.TempDir())

	m := &Manager{config: DefaultConfig(), controlsInitialized: true}
	m.config.Enabled = true // night light keeps the controls
	panel := &outputState{id: 1, rampSize: 1024}
	other := &outputState{id: 2, rampSize: 1024}
	m.outputs.Store(1, panel)
	m.outputs.Store(2, other)
	m.outputNames.Store(1, "eDP-1")
	m.outputNames.Store(2, "DP-1")
	drain := startTestActor(t, m)

	assert.NoError(t, m.SetHDRBrightness("eDP-1", 40))
	drain()
	assert.True(t, panel.hdr)
	assert.InDelta(t, 0.84, panel.hdrLight, 1e-9)
	assert.False(t, other.hdr, "the external screen is left alone")
	assert.Empty(t, LoadConfig().HDRBrightness, "not saved")

	assert.NoError(t, m.SetHDRBrightness("eDP-1", 0))
	drain()
	assert.InDelta(t, 0.021, panel.hdrLight, 1e-9, "never completely dark")

	assert.NoError(t, m.SetHDRBrightness("eDP-1", -1))
	drain()
	assert.False(t, panel.hdr, "back to normal after leaving HDR")
	assert.Empty(t, m.GetState().Config.HDRBrightness, "the published state follows")

	m.config.Enabled = false
	assert.False(t, m.needsControls())
	m.config.HDRBrightness = map[string]int{"eDP-1": 100}
	assert.True(t, m.needsControls(), "full brightness is above normal white")
	m.config.HDRBrightness["eDP-1"] = 60
	assert.True(t, m.needsControls())

	hotplugged := &outputState{id: 3}
	assert.True(t, m.applyConfiguredICCForOutput(hotplugged, "eDP-1", m.configSnapshot()))
	assert.InDelta(t, 1.26, hotplugged.hdrLight, 1e-9, "a panel that comes back is dimmed again")
}
