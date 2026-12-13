## Unit tests for the optional SteamVR overlay module (`xr/overlay`) that run without SteamVR.

import
  std/[dynlib, math, os],
  vmath,
  xr/overlay

# Verify C-ABI struct sizes match Linux x86_64 OpenVR headers (including 4-byte packed controller state).
block:
  doAssert sizeof(OvrMatrix34) == 48
  doAssert sizeof(OvrTrackedDevicePose) == 80
  doAssert sizeof(OvrControllerState) == 60

# Standing transform at yaw=0 faces +Z with +X right and +Y up.
block:
  let m = makeStandingTransform(vec3(1.5'f32, 0.84'f32, -2.0'f32), 0.0'f32)
  doAssert abs(m.m[0][0] - 1.0'f32) < 1e-5'f32
  doAssert abs(m.m[1][1] - 1.0'f32) < 1e-5'f32
  doAssert abs(m.m[2][2] - 1.0'f32) < 1e-5'f32
  doAssert abs(m.m[0][3] - 1.5'f32) < 1e-5'f32
  doAssert abs(m.m[1][3] - 0.84'f32) < 1e-5'f32
  doAssert abs(m.m[2][3] + 2.0'f32) < 1e-5'f32

# Standing transform rotated -90 deg faces -X (back toward origin from +X).
block:
  let m = makeStandingTransform(vec3(2.0'f32, 0.0'f32, 0.0'f32), -PI.float32 * 0.5'f32)
  doAssert abs(m.m[0][2] + 1.0'f32) < 1e-5'f32 # +Z normal points -X
  doAssert abs(m.m[2][0] - 1.0'f32) < 1e-5'f32 # +X right points +Z

# Raw OpenVR pose converts HMD forward along -Z.
block:
  var raw = OvrTrackedDevicePose(poseIsValid: true, deviceIsConnected: true)
  raw.deviceToAbsoluteTracking = makeStandingTransform(vec3(0.2'f32, 1.65'f32, 0.4'f32), 0.0'f32)
  let pose = raw.toDevicePose()
  doAssert pose.valid and pose.connected
  doAssert abs(pose.pos.y - 1.65'f32) < 1e-5'f32
  doAssert abs(pose.forward.z + 1.0'f32) < 1e-5'f32

# Controller button bitmask helper.
block:
  let st = VrControllerInput(connected: true, buttonPressed: buttonMask(OvrButtonTouchpadOrStick))
  doAssert st.isButtonDown(OvrButtonTouchpadOrStick)
  doAssert not st.isButtonDown(OvrButtonMenu)

# Missing library raises VrOverlayError cleanly instead of crashing.
block:
  var raised = false
  try:
    discard initVrOverlay("/nonexistent/libopenvr_api.so")
  except VrOverlayError:
    raised = true
  doAssert raised

# When SteamVR is installed locally, verify libopenvr_api.so loads and exports its C entrypoints.
block:
  for candidate in candidateOpenVrPaths():
    if fileExists(candidate):
      let lib = loadLib(candidate)
      doAssert lib != nil
      defer: unloadLib(lib)
      doAssert symAddr(lib, "VR_InitInternal") != nil
      doAssert symAddr(lib, "VR_ShutdownInternal") != nil
      doAssert symAddr(lib, "VR_GetGenericInterface") != nil
      doAssert symAddr(lib, "VR_GetVRInitErrorAsEnglishDescription") != nil
      break
