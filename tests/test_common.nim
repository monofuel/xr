import std/math

import vmath

import xr/common

# XrResultCode values match OpenXR spec
block:
  doAssert XrResultCode(0) == xrSuccess
  doAssert XrResultCode(1) == xrTimeoutExpired
  doAssert XrResultCode(-1) == xrErrorValidationFailure
  doAssert XrResultCode(-2) == xrErrorRuntimeFailure
  doAssert XrResultCode(-51) == xrErrorRuntimeUnavailable

# isSuccess
block:
  doAssert xrSuccess.isSuccess
  doAssert xrTimeoutExpired.isSuccess
  doAssert xrSessionLossPending.isSuccess
  doAssert not xrErrorValidationFailure.isSuccess
  doAssert not xrErrorRuntimeFailure.isSuccess
  doAssert not xrErrorRuntimeUnavailable.isSuccess

# XrSessionState values match OpenXR spec
block:
  doAssert XrSessionState(0) == xrSessionStateUnknown
  doAssert XrSessionState(1) == xrSessionStateIdle
  doAssert XrSessionState(2) == xrSessionStateReady
  doAssert XrSessionState(5) == xrSessionStateFocused
  doAssert XrSessionState(8) == xrSessionStateExiting

# XrFormFactor values
block:
  doAssert XrFormFactor(1) == xrFormFactorHeadMountedDisplay
  doAssert XrFormFactor(2) == xrFormFactorHandheldDisplay

# XrActionType values
block:
  doAssert XrActionType(1) == xrActionTypeBooleanInput
  doAssert XrActionType(2) == xrActionTypeFloatInput
  doAssert XrActionType(3) == xrActionTypeVector2fInput
  doAssert XrActionType(4) == xrActionTypePoseInput
  doAssert XrActionType(100) == xrActionTypeVibrationOutput

# XrReferenceSpaceType values
block:
  doAssert XrReferenceSpaceType(1) == xrReferenceSpaceTypeView
  doAssert XrReferenceSpaceType(2) == xrReferenceSpaceTypeLocal
  doAssert XrReferenceSpaceType(3) == xrReferenceSpaceTypeStage

# vmath converters
block:
  let v2 = XrVector2f(x: 1.0, y: 2.0)
  let vmathV2 = v2.toVec2()
  doAssert vmathV2.x == 1.0
  doAssert vmathV2.y == 2.0
  let back = vmathV2.toXrVector2f()
  doAssert back.x == 1.0
  doAssert back.y == 2.0

block:
  let v3 = XrVector3f(x: 1.0, y: 2.0, z: 3.0)
  let vmathV3 = v3.toVec3()
  doAssert vmathV3.x == 1.0
  doAssert vmathV3.y == 2.0
  doAssert vmathV3.z == 3.0
  let back = vmathV3.toXrVector3f()
  doAssert back.x == 1.0
  doAssert back.y == 2.0
  doAssert back.z == 3.0

block:
  let q = XrQuaternionf(x: 0.0, y: 0.0, z: 0.0, w: 1.0)
  let vmathQ = q.toQuat()
  doAssert vmathQ.x == 0.0
  doAssert vmathQ.y == 0.0
  doAssert vmathQ.z == 0.0
  doAssert vmathQ.w == 1.0
  let back = vmathQ.toXrQuaternionf()
  doAssert back.x == 0.0
  doAssert back.w == 1.0

# Pose to Mat4 (identity pose = identity matrix)
block:
  let pose = XrPosef(
    orientation: XrQuaternionf(x: 0.0, y: 0.0, z: 0.0, w: 1.0),
    position: XrVector3f(x: 0.0, y: 0.0, z: 0.0)
  )
  let m = pose.toMat4()
  doAssert m[0, 0] == 1.0
  doAssert m[1, 1] == 1.0
  doAssert m[2, 2] == 1.0
  doAssert m[3, 3] == 1.0
  doAssert m[3, 0] == 0.0
  doAssert m[3, 1] == 0.0
  doAssert m[3, 2] == 0.0

# Pose with translation
block:
  let pose = XrPosef(
    orientation: XrQuaternionf(x: 0.0, y: 0.0, z: 0.0, w: 1.0),
    position: XrVector3f(x: 1.0, y: 2.0, z: 3.0)
  )
  let m = pose.toMat4()
  doAssert m[3, 0] == 1.0
  doAssert m[3, 1] == 2.0
  doAssert m[3, 2] == 3.0

# Symmetric FOV matches vmath perspective
block:
  const
    a = 0.6'f32
    b = 0.5'f32
    nearZ = 0.05'f32
    farZ = 100.0'f32
    tol = 1e-5'f32
  let
    fov = XrFovf(angleLeft: -a, angleRight: a, angleDown: -b, angleUp: b)
    got = fov.toProjectionMat4(nearZ, farZ)
    fovyDeg = 2'f32 * b * 180'f32 / PI.float32
    aspect = tan(a) / tan(b)
    expected = perspective(fovyDeg, aspect, nearZ, farZ)
  for col in 0 .. 3:
    for row in 0 .. 3:
      doAssert abs(got[col, row] - expected[col, row]) < tol

# Asymmetric FOV sanity check
block:
  const
    nearZ = 0.05'f32
    farZ = 100.0'f32
    tol = 1e-5'f32
  let
    fov = XrFovf(
      angleLeft: -0.9'f32,
      angleRight: 0.5'f32,
      angleDown: -0.6'f32,
      angleUp: 0.7'f32
    )
    m = fov.toProjectionMat4(nearZ, farZ)
    expectedX = (tan(0.5'f32) + tan(-0.9'f32)) / (tan(0.5'f32) - tan(-0.9'f32))
    expectedY = (tan(0.7'f32) + tan(-0.6'f32)) / (tan(0.7'f32) - tan(-0.6'f32))
  doAssert m[2, 0] < 0'f32
  doAssert abs(m[2, 0] - expectedX) < tol
  doAssert abs(m[2, 1] - expectedY) < tol
  doAssert m[0, 0] > 0'f32
  doAssert m[1, 1] > 0'f32
  doAssert m[2, 3] == -1'f32
  doAssert m[3, 3] == 0'f32
  let
    halfWidth = (0.5'f32 - (-0.9'f32)) / 2'f32
    halfHeight = (0.7'f32 - (-0.6'f32)) / 2'f32
    symFov = XrFovf(
      angleLeft: -halfWidth,
      angleRight: halfWidth,
      angleDown: -halfHeight,
      angleUp: halfHeight
    )
    sym = symFov.toProjectionMat4(nearZ, farZ)
  doAssert abs(sym[2, 0]) < tol

# xrShouldRunFrameLoop
block:
  doAssert xrShouldRunFrameLoop(xrSessionStateReady)
  doAssert xrShouldRunFrameLoop(xrSessionStateSynchronized)
  doAssert xrShouldRunFrameLoop(xrSessionStateVisible)
  doAssert xrShouldRunFrameLoop(xrSessionStateFocused)
  doAssert not xrShouldRunFrameLoop(xrSessionStateUnknown)
  doAssert not xrShouldRunFrameLoop(xrSessionStateIdle)
  doAssert not xrShouldRunFrameLoop(xrSessionStateStopping)
  doAssert not xrShouldRunFrameLoop(xrSessionStateLossPending)
  doAssert not xrShouldRunFrameLoop(xrSessionStateExiting)

# xrShouldRenderEyes
block:
  doAssert not xrShouldRenderEyes(xrSessionStateUnknown)
  doAssert not xrShouldRenderEyes(xrSessionStateIdle)
  doAssert not xrShouldRenderEyes(xrSessionStateReady)
  doAssert not xrShouldRenderEyes(xrSessionStateSynchronized)
  doAssert xrShouldRenderEyes(xrSessionStateVisible)
  doAssert xrShouldRenderEyes(xrSessionStateFocused)
  doAssert not xrShouldRenderEyes(xrSessionStateStopping)
  doAssert not xrShouldRenderEyes(xrSessionStateLossPending)
  doAssert not xrShouldRenderEyes(xrSessionStateExiting)

# xrIsTerminal
block:
  doAssert not xrIsTerminal(xrSessionStateUnknown)
  doAssert not xrIsTerminal(xrSessionStateIdle)
  doAssert not xrIsTerminal(xrSessionStateReady)
  doAssert not xrIsTerminal(xrSessionStateSynchronized)
  doAssert not xrIsTerminal(xrSessionStateVisible)
  doAssert not xrIsTerminal(xrSessionStateFocused)
  doAssert not xrIsTerminal(xrSessionStateStopping)
  doAssert xrIsTerminal(xrSessionStateLossPending)
  doAssert xrIsTerminal(xrSessionStateExiting)

# isLossCode
block:
  doAssert isLossCode(xrErrorSessionLost)
  doAssert isLossCode(xrErrorInstanceLost)
  doAssert not isLossCode(xrSuccess)
  doAssert not isLossCode(xrSessionLossPending)
  doAssert not isLossCode(xrErrorRuntimeFailure)
  doAssert not isLossCode(xrErrorRuntimeUnavailable)

# isLossCode over raw results, including codes XrResultCode does not name.
# Extension results live far outside the enum's range, so the raw overload has
# to answer without ever converting.
block:
  doAssert isLossCode(-17'i32)
  doAssert isLossCode(-13'i32)
  doAssert not isLossCode(0'i32)
  doAssert not isLossCode(4'i32) # XR_EVENT_UNAVAILABLE
  doAssert not isLossCode(-43'i32) # unnamed hole in XrResultCode
  doAssert not isLossCode(-1000101000'i32) # extension-specific result

# markXrLost / xrLost / clearXrLost latch
block:
  clearXrLost()
  doAssert not xrLost()
  markXrLost()
  doAssert xrLost()
  markXrLost()
  doAssert xrLost()
  clearXrLost()
  doAssert not xrLost()

# Synthetic session-state transition walk
block:
  let walk = [
    (xrSessionStateIdle, false, false),
    (xrSessionStateReady, true, false),
    (xrSessionStateSynchronized, true, false),
    (xrSessionStateVisible, true, true),
    (xrSessionStateFocused, true, true),
    (xrSessionStateVisible, true, true),
    (xrSessionStateSynchronized, true, false),
    (xrSessionStateStopping, false, false),
    (xrSessionStateIdle, false, false),
  ]
  for (state, expectFrame, expectRender) in walk:
    doAssert xrShouldRunFrameLoop(state) == expectFrame
    doAssert xrShouldRenderEyes(state) == expectRender
