## Optional SteamVR overlay support for `xr` (`import xr/overlay`).
##
## Why this module is separate and uses OpenVR instead of OpenXR:
## SteamVR moved standard VR applications to OpenXR, which the core `xr` module wraps.
## However, OpenXR's overlay extension (`XR_EXTX_overlay`) remains provisional and is not
## implemented by SteamVR's OpenXR runtime. SteamVR overlays (including Valve's own
## dashboard, OVR Toolkit, XSOverlay, and wlx-overlay-s on SteamVR) still use OpenVR's
## `IVROverlay` C API (`libopenvr_api.so`).
##
## Design constraints:
## - Never imported or re-exported by `src/xr.nim`, so standard OpenXR users incur zero
##   compile-time or link-time cost.
## - Dynamically loads `libopenvr_api.so` at runtime via `std/dynlib`, so binaries that
##   import `xr/overlay` for an optional `--vr` mode still build and run cleanly on hosts
##   without SteamVR installed.
## - Exposes a thin `vmath`-typed API so a future OpenXR `XR_EXTX_overlay` or Monado
##   backend can be swapped in behind the same calls.

import
  std/[dynlib, math, os],
  vmath

type
  VrOverlayError* = object of ValueError

  OvrMatrix34* = object
    m*: array[3, array[4, float32]]

  OvrVector3* = object
    v*: array[3, float32]

  OvrTexture* = object
    handle*: pointer
    textureType*: int32
    colorSpace*: int32

  OvrTextureBounds* = object
    uMin*: float32
    vMin*: float32
    uMax*: float32
    vMax*: float32

  OvrTrackedDevicePose* = object
    deviceToAbsoluteTracking*: OvrMatrix34
    velocity*: OvrVector3
    angularVelocity*: OvrVector3
    trackingResult*: int32
    poseIsValid*: bool
    deviceIsConnected*: bool

  OvrControllerAxis* = object
    x*: float32
    y*: float32

  OvrControllerState* {.packed.} = object
    ## Linux/macOS OpenVR preserves 4-byte packing on VRControllerState001_t (60 bytes total).
    packetNum*: uint32
    buttonPressed*: uint64
    buttonTouched*: uint64
    axis*: array[5, OvrControllerAxis]

  VrDevicePose* = object
    valid*: bool
    connected*: bool
    pos*: Vec3
    right*: Vec3
    up*: Vec3
    forward*: Vec3

  VrControllerInput* = object
    connected*: bool
    buttonPressed*: uint64
    buttonTouched*: uint64
    trigger*: float32
    stickX*: float32
    stickY*: float32

  VrOverlayHandle* = uint64

  VrOverlayContext* = ref object
    lib: LibHandle
    sysTable: ptr array[47, pointer]
    ovTable: ptr array[64, pointer]
    shutdownProc: proc() {.cdecl.}
    initialized*: bool

  VrOverlay* = ref object
    ctx*: VrOverlayContext
    handle*: VrOverlayHandle
    key*: string
    visible*: bool

const
  # OpenVR interface versions verified against SteamVR Linux vrclient.so and openvr v2.12.14+.
  OvrSystemInterface = "FnTable:IVRSystem_023"
  OvrOverlayInterface = "FnTable:IVROverlay_028"

  OvrAppOverlay* = 2'i32
  OvrOriginSeated* = 0'i32
  OvrOriginStanding* = 1'i32

  OvrTextureOpenGl* = 1'i32
  OvrColorSpaceAuto* = 0'i32
  OvrColorSpaceGamma* = 1'i32
  OvrColorSpaceLinear* = 2'i32

  OvrRoleLeftHand* = 1'i32
  OvrRoleRightHand* = 2'i32
  OvrHmdDeviceIndex* = 0'u32
  OvrMaxTrackedDevices = 64

  # VROverlayFlags bit values from openvr_capi.h.
  OvrFlagSideBySideParallel* = 1024'i32
  OvrFlagVisibleInDashboard* = 32768'i32
  OvrFlagIsPremultiplied* = 2097152'i32
  OvrFlagNoBackside* = 536870912'i32

  # EVRButtonId bit positions for VrControllerInput.isButtonDown().
  OvrButtonSystem* = 0
  OvrButtonMenu* = 1
  OvrButtonGrip* = 2
  OvrButtonA* = 7
  OvrButtonTouchpadOrStick* = 32
  OvrButtonTrigger* = 33
  OvrButtonIndexJoystick* = 35

  # Verified FnTable slot indices for IVRSystem_023.
  SysSlotGetDeviceToAbsoluteTrackingPose = 11
  SysSlotGetTrackedDeviceIndexForControllerRole = 17
  SysSlotIsTrackedDeviceConnected = 20
  SysSlotGetControllerState = 34

  # Verified FnTable slot indices for IVROverlay_028.
  OvSlotCreateOverlay = 1
  OvSlotDestroyOverlay = 3
  OvSlotGetOverlayErrorNameFromEnum = 8
  OvSlotSetOverlayFlag = 11
  OvSlotSetOverlayAlpha = 16
  OvSlotSetOverlayTexelAspect = 18
  OvSlotSetOverlaySortOrder = 20
  OvSlotSetOverlayWidthInMeters = 22
  OvSlotSetOverlayCurvature = 24
  OvSlotSetOverlayTextureColorSpace = 28
  OvSlotSetOverlayTextureBounds = 30
  OvSlotSetOverlayTransformAbsolute = 33
  OvSlotSetOverlayTransformTrackedDeviceRelative = 35
  OvSlotShowOverlay = 43
  OvSlotHideOverlay = 44
  OvSlotIsOverlayVisible = 45
  OvSlotWaitFrameSync = 47
  OvSlotSetOverlayTexture = 60
  OvSlotClearOverlayTexture = 61
  OvSlotSetOverlayRaw = 62

static:
  doAssert sizeof(OvrMatrix34) == 48
  doAssert sizeof(OvrTrackedDevicePose) == 80
  doAssert sizeof(OvrControllerState) == 60

type
  InitInternalProc = proc(peError: ptr int32, eType: int32): int {.cdecl.}
  ShutdownInternalProc = proc() {.cdecl.}
  GetGenericInterfaceProc = proc(pchVersion: cstring, peError: ptr int32): pointer {.cdecl.}
  GetInitErrorSymbolProc = proc(err: int32): cstring {.cdecl.}

  GetDevicePosesProc = proc(eOrigin: int32, fPredicted: cfloat, pPoses: ptr OvrTrackedDevicePose, count: uint32) {.cdecl.}
  GetControllerIdxProc = proc(role: int32): uint32 {.cdecl.}
  IsConnectedProc = proc(idx: uint32): bool {.cdecl.}
  GetControllerStateProc = proc(idx: uint32, pState: ptr OvrControllerState, size: uint32): bool {.cdecl.}

  CreateOverlayProc = proc(key, name: cstring, pHandle: ptr VrOverlayHandle): int32 {.cdecl.}
  DestroyOverlayProc = proc(handle: VrOverlayHandle): int32 {.cdecl.}
  GetOvErrorNameProc = proc(err: int32): cstring {.cdecl.}
  SetOvFlagProc = proc(handle: VrOverlayHandle, flag: int32, enabled: bool): int32 {.cdecl.}
  SetOvFloatProc = proc(handle: VrOverlayHandle, val: cfloat): int32 {.cdecl.}
  SetOvUint32Proc = proc(handle: VrOverlayHandle, val: uint32): int32 {.cdecl.}
  SetOvInt32Proc = proc(handle: VrOverlayHandle, val: int32): int32 {.cdecl.}
  SetOvBoundsProc = proc(handle: VrOverlayHandle, bounds: ptr OvrTextureBounds): int32 {.cdecl.}
  SetOvAbsTransformProc = proc(handle: VrOverlayHandle, origin: int32, mat: ptr OvrMatrix34): int32 {.cdecl.}
  SetOvDevTransformProc = proc(handle: VrOverlayHandle, devIdx: uint32, mat: ptr OvrMatrix34): int32 {.cdecl.}
  OverlayHandleProc = proc(handle: VrOverlayHandle): int32 {.cdecl.}
  OverlayBoolProc = proc(handle: VrOverlayHandle): bool {.cdecl.}
  WaitFrameSyncProc = proc(timeoutMs: uint32): int32 {.cdecl.}
  SetOvTextureProc = proc(handle: VrOverlayHandle, tex: ptr OvrTexture): int32 {.cdecl.}
  SetOvRawProc = proc(handle: VrOverlayHandle, buf: pointer, w, h, bpp: uint32): int32 {.cdecl.}

proc buttonMask*(buttonId: int): uint64 =
  ## Return the OpenVR bitmask for an EVRButtonId index.
  1'u64 shl uint64(buttonId)

proc isButtonDown*(state: VrControllerInput, buttonId: int): bool =
  ## Return true when the requested OpenVR controller button is currently pressed.
  state.connected and (state.buttonPressed and buttonMask(buttonId)) != 0'u64

proc makeStandingTransform*(pos: Vec3, yawRad: float32, pitchRad = 0.0'f32): OvrMatrix34 =
  ## Build a right-handed OpenVR 3x4 standing-space transform at `pos` facing `yawRad` (+Z at yaw 0).
  let
    cy = cos(yawRad)
    sy = sin(yawRad)
    cp = cos(pitchRad)
    sp = sin(pitchRad)
  result.m[0] = [cy, sy * sp, sy * cp, pos.x]
  result.m[1] = [0.0'f32, cp, -sp, pos.y]
  result.m[2] = [-sy, cy * sp, cy * cp, pos.z]

proc toDevicePose*(raw: OvrTrackedDevicePose): VrDevicePose =
  ## Convert a raw OpenVR tracked device pose into vmath basis vectors (forward points down -Z).
  let m = raw.deviceToAbsoluteTracking.m
  VrDevicePose(
    valid: raw.poseIsValid,
    connected: raw.deviceIsConnected,
    pos: vec3(m[0][3], m[1][3], m[2][3]),
    right: vec3(m[0][0], m[1][0], m[2][0]),
    up: vec3(m[0][1], m[1][1], m[2][1]),
    forward: vec3(-m[0][2], -m[1][2], -m[2][2])
  )

proc candidateOpenVrPaths*(): seq[string] =
  ## List candidate filesystem paths and library names for SteamVR's `libopenvr_api.so`.
  let home = getHomeDir()
  let envPath = getEnv("OPENVR_API_PATH", "")
  if envPath.len > 0:
    result.add(envPath)
  result.add("libopenvr_api.so")
  result.add(home / ".local/share/Steam/steamapps/common/SteamVR/bin/linux64/libopenvr_api.so")
  result.add(home / ".steam/steam/steamapps/common/SteamVR/bin/linux64/libopenvr_api.so")

proc openVrErrorText(ctx: VrOverlayContext, code: int32): string =
  ## Format a human-readable OpenVR overlay error string from an EVROverlayError code.
  if ctx != nil and ctx.ovTable != nil and ctx.ovTable[OvSlotGetOverlayErrorNameFromEnum] != nil:
    let fn = cast[GetOvErrorNameProc](ctx.ovTable[OvSlotGetOverlayErrorNameFromEnum])
    let txt = fn(code)
    if txt != nil:
      return $txt & " (" & $code & ")"
  "EVROverlayError(" & $code & ")"

proc checkOv(ctx: VrOverlayContext, code: int32, op: string) =
  ## Raise VrOverlayError when an OpenVR IVROverlay call returns a non-zero error code.
  if code != 0'i32:
    raise newException(VrOverlayError, op & " failed: " & ctx.openVrErrorText(code))

proc initVrOverlay*(libraryPath = ""): VrOverlayContext =
  ## Dynamically load `libopenvr_api.so` and initialize a SteamVR overlay client context.
  var lib: LibHandle = nil
  var tried: seq[string]
  if libraryPath.len > 0:
    tried.add(libraryPath)
    lib = loadLib(libraryPath)
  else:
    for p in candidateOpenVrPaths():
      tried.add(p)
      if p.contains('/') and not fileExists(p):
        continue
      lib = loadLib(p)
      if lib != nil:
        break
  if lib == nil:
    raise newException(VrOverlayError, "Could not load libopenvr_api.so (tried: " & $tried & ").")

  let initFn = cast[InitInternalProc](lib.symAddr("VR_InitInternal"))
  let shutdownFn = cast[ShutdownInternalProc](lib.symAddr("VR_ShutdownInternal"))
  let getIfaceFn = cast[GetGenericInterfaceProc](lib.symAddr("VR_GetGenericInterface"))
  let errSymFn = cast[GetInitErrorSymbolProc](lib.symAddr("VR_GetVRInitErrorAsSymbol"))
  if initFn == nil or shutdownFn == nil or getIfaceFn == nil:
    unloadLib(lib)
    raise newException(VrOverlayError, "Loaded libopenvr_api.so is missing required flat C entrypoints.")

  var initErr: int32 = 0
  discard initFn(addr initErr, OvrAppOverlay)
  if initErr != 0'i32:
    let sym = if errSymFn != nil: $errSymFn(initErr) else: $initErr
    unloadLib(lib)
    raise newException(VrOverlayError, "SteamVR VR_InitInternal(Overlay) failed: " & sym &
      " (is SteamVR running?).")

  var sysErr: int32 = 0
  let sysPtr = getIfaceFn(OvrSystemInterface.cstring, addr sysErr)
  var ovErr: int32 = 0
  let ovPtr = getIfaceFn(OvrOverlayInterface.cstring, addr ovErr)
  if sysPtr == nil or sysErr != 0'i32 or ovPtr == nil or ovErr != 0'i32:
    shutdownFn()
    unloadLib(lib)
    raise newException(VrOverlayError, "Failed to acquire SteamVR FnTable interfaces (sysErr=" &
      $sysErr & ", ovErr=" & $ovErr & ").")

  VrOverlayContext(
    lib: lib,
    sysTable: cast[ptr array[47, pointer]](sysPtr),
    ovTable: cast[ptr array[64, pointer]](ovPtr),
    shutdownProc: shutdownFn,
    initialized: true
  )

proc shutdown*(ctx: VrOverlayContext) =
  ## Shut down the SteamVR overlay connection and unload `libopenvr_api.so`.
  if ctx == nil or not ctx.initialized:
    return
  ctx.initialized = false
  if ctx.shutdownProc != nil:
    ctx.shutdownProc()
  ctx.sysTable = nil
  ctx.ovTable = nil
  if ctx.lib != nil:
    unloadLib(ctx.lib)
    ctx.lib = nil

proc createOverlay*(ctx: VrOverlayContext, key, friendlyName: string): VrOverlay =
  ## Create a new floating SteamVR overlay quad identified by a unique reverse-DNS key.
  if ctx == nil or not ctx.initialized:
    raise newException(VrOverlayError, "VrOverlayContext is not initialized.")
  let fn = cast[CreateOverlayProc](ctx.ovTable[OvSlotCreateOverlay])
  var handle: VrOverlayHandle = 0
  ctx.checkOv(fn(key.cstring, friendlyName.cstring, addr handle), "CreateOverlay")
  VrOverlay(ctx: ctx, handle: handle, key: key)

proc destroy*(ov: VrOverlay) =
  ## Destroy the SteamVR overlay handle and release compositor resources.
  if ov == nil or ov.handle == 0 or ov.ctx == nil or not ov.ctx.initialized:
    return
  let fn = cast[DestroyOverlayProc](ov.ctx.ovTable[OvSlotDestroyOverlay])
  discard fn(ov.handle)
  ov.handle = 0
  ov.visible = false

proc show*(ov: VrOverlay) =
  ## Make the overlay visible in the SteamVR compositor.
  let fn = cast[OverlayHandleProc](ov.ctx.ovTable[OvSlotShowOverlay])
  ov.ctx.checkOv(fn(ov.handle), "ShowOverlay")
  ov.visible = true

proc hide*(ov: VrOverlay) =
  ## Hide the overlay without destroying it.
  let fn = cast[OverlayHandleProc](ov.ctx.ovTable[OvSlotHideOverlay])
  ov.ctx.checkOv(fn(ov.handle), "HideOverlay")
  ov.visible = false

proc isVisible*(ov: VrOverlay): bool =
  ## Query whether SteamVR currently marks this overlay visible.
  if ov == nil or ov.handle == 0 or ov.ctx == nil or not ov.ctx.initialized:
    return false
  let fn = cast[OverlayBoolProc](ov.ctx.ovTable[OvSlotIsOverlayVisible])
  fn(ov.handle)

proc setWidthMeters*(ov: VrOverlay, widthMeters: float32) =
  ## Set the physical width of the overlay quad in meters (height follows texture aspect).
  let fn = cast[SetOvFloatProc](ov.ctx.ovTable[OvSlotSetOverlayWidthInMeters])
  ov.ctx.checkOv(fn(ov.handle, widthMeters.cfloat), "SetOverlayWidthInMeters")

proc setAlpha*(ov: VrOverlay, alpha: float32) =
  ## Set global opacity multiplier in [0, 1] for the overlay quad.
  let fn = cast[SetOvFloatProc](ov.ctx.ovTable[OvSlotSetOverlayAlpha])
  ov.ctx.checkOv(fn(ov.handle, clamp(alpha, 0.0'f32, 1.0'f32).cfloat), "SetOverlayAlpha")

proc setTexelAspect*(ov: VrOverlay, aspect: float32) =
  ## Set pixel aspect ratio for the overlay texture (1.0 for square pixels).
  let fn = cast[SetOvFloatProc](ov.ctx.ovTable[OvSlotSetOverlayTexelAspect])
  ov.ctx.checkOv(fn(ov.handle, aspect.cfloat), "SetOverlayTexelAspect")

proc setSortOrder*(ov: VrOverlay, order: uint32) =
  ## Set overlay depth sort order relative to other SteamVR overlays.
  let fn = cast[SetOvUint32Proc](ov.ctx.ovTable[OvSlotSetOverlaySortOrder])
  ov.ctx.checkOv(fn(ov.handle, order), "SetOverlaySortOrder")

proc setCurvature*(ov: VrOverlay, curvature: float32) =
  ## Set horizontal cylindrical curvature in [0, 1] (0 = flat quad).
  let fn = cast[SetOvFloatProc](ov.ctx.ovTable[OvSlotSetOverlayCurvature])
  ov.ctx.checkOv(fn(ov.handle, clamp(curvature, 0.0'f32, 1.0'f32).cfloat), "SetOverlayCurvature")

proc setFlag*(ov: VrOverlay, flag: int32, enabled: bool) =
  ## Enable or disable an OpenVR VROverlayFlags bit (such as side-by-side stereo).
  let fn = cast[SetOvFlagProc](ov.ctx.ovTable[OvSlotSetOverlayFlag])
  ov.ctx.checkOv(fn(ov.handle, flag, enabled), "SetOverlayFlag")

proc setTextureColorSpace*(ov: VrOverlay, colorSpace: int32) =
  ## Configure whether SteamVR interprets the submitted texture as Auto, Gamma, or Linear.
  let fn = cast[SetOvInt32Proc](ov.ctx.ovTable[OvSlotSetOverlayTextureColorSpace])
  ov.ctx.checkOv(fn(ov.handle, colorSpace), "SetOverlayTextureColorSpace")

proc setTextureBounds*(ov: VrOverlay, uMin, vMin, uMax, vMax: float32) =
  ## Set UV sampling bounds (use vMin=1, vMax=0 to flip OpenGL bottom-up textures right-side-up).
  let fn = cast[SetOvBoundsProc](ov.ctx.ovTable[OvSlotSetOverlayTextureBounds])
  var bounds = OvrTextureBounds(uMin: uMin, vMin: vMin, uMax: uMax, vMax: vMax)
  ov.ctx.checkOv(fn(ov.handle, addr bounds), "SetOverlayTextureBounds")

proc setTransformAbsolute*(ov: VrOverlay, mat: OvrMatrix34, origin = OvrOriginStanding) =
  ## Position and orient the overlay in standing or seated VR playspace coordinates.
  let fn = cast[SetOvAbsTransformProc](ov.ctx.ovTable[OvSlotSetOverlayTransformAbsolute])
  var m = mat
  ov.ctx.checkOv(fn(ov.handle, origin, addr m), "SetOverlayTransformAbsolute")

proc setTransformStanding*(ov: VrOverlay, pos: Vec3, yawRad: float32, pitchRad = 0.0'f32) =
  ## Place the overlay upright in standing VR space at `pos` facing `yawRad`.
  ov.setTransformAbsolute(makeStandingTransform(pos, yawRad, pitchRad), OvrOriginStanding)

proc setTransformTrackedDevice*(ov: VrOverlay, deviceIndex: uint32, localMat: OvrMatrix34) =
  ## Attach the overlay relative to a tracked device (such as a controller wrist).
  let fn = cast[SetOvDevTransformProc](ov.ctx.ovTable[OvSlotSetOverlayTransformTrackedDeviceRelative])
  var m = localMat
  ov.ctx.checkOv(fn(ov.handle, deviceIndex, addr m), "SetOverlayTransformTrackedDeviceRelative")

proc setTextureGl*(ov: VrOverlay, glTexId: uint32, colorSpace = OvrColorSpaceAuto) =
  ## Submit an OpenGL 2D texture handle directly to the SteamVR overlay compositor.
  let fn = cast[SetOvTextureProc](ov.ctx.ovTable[OvSlotSetOverlayTexture])
  var tex = OvrTexture(
    handle: cast[pointer](uint(glTexId)),
    textureType: OvrTextureOpenGl,
    colorSpace: colorSpace
  )
  ov.ctx.checkOv(fn(ov.handle, addr tex), "SetOverlayTexture")

proc setRawRgba*(ov: VrOverlay, pixels: pointer, width, height: uint32) =
  ## Submit a CPU RGBA8 pixel buffer as a fallback when GL texture handoff is unavailable.
  let fn = cast[SetOvRawProc](ov.ctx.ovTable[OvSlotSetOverlayRaw])
  ov.ctx.checkOv(fn(ov.handle, pixels, width, height, 4'u32), "SetOverlayRaw")

proc clearTexture*(ov: VrOverlay) =
  ## Detach the current texture from the overlay so the caller can safely resize or delete it.
  let fn = cast[OverlayHandleProc](ov.ctx.ovTable[OvSlotClearOverlayTexture])
  ov.ctx.checkOv(fn(ov.handle), "ClearOverlayTexture")

proc waitFrameSync*(ctx: VrOverlayContext, timeoutMs = 33'u32) =
  ## Yield briefly until SteamVR's next overlay compositor frame sync.
  if ctx == nil or not ctx.initialized:
    return
  let fn = cast[WaitFrameSyncProc](ctx.ovTable[OvSlotWaitFrameSync])
  discard fn(timeoutMs)

proc getHmdPose*(ctx: VrOverlayContext, origin = OvrOriginStanding): VrDevicePose =
  ## Query the current HMD position and orientation basis vectors in standing or seated space.
  if ctx == nil or not ctx.initialized:
    return VrDevicePose()
  var poses: array[1, OvrTrackedDevicePose]
  let fn = cast[GetDevicePosesProc](ctx.sysTable[SysSlotGetDeviceToAbsoluteTrackingPose])
  fn(origin, 0.0'f32, addr poses[0], 1'u32)
  poses[0].toDevicePose()

proc getControllerIndex*(ctx: VrOverlayContext, role: int32): uint32 =
  ## Look up the tracked device index for the left or right hand controller (returns uint32.high if absent).
  if ctx == nil or not ctx.initialized:
    return high(uint32)
  let fn = cast[GetControllerIdxProc](ctx.sysTable[SysSlotGetTrackedDeviceIndexForControllerRole])
  fn(role)

proc getControllerState*(ctx: VrOverlayContext, role: int32): VrControllerInput =
  ## Poll raw button bitmasks and primary analog axes for the left or right VR controller.
  if ctx == nil or not ctx.initialized:
    return VrControllerInput()
  let idx = ctx.getControllerIndex(role)
  if idx >= uint32(OvrMaxTrackedDevices):
    return VrControllerInput()
  let connFn = cast[IsConnectedProc](ctx.sysTable[SysSlotIsTrackedDeviceConnected])
  if not connFn(idx):
    return VrControllerInput()
  var raw: OvrControllerState
  let stateFn = cast[GetControllerStateProc](ctx.sysTable[SysSlotGetControllerState])
  if not stateFn(idx, addr raw, uint32(sizeof(raw))):
    return VrControllerInput()
  VrControllerInput(
    connected: true,
    buttonPressed: raw.buttonPressed,
    buttonTouched: raw.buttonTouched,
    stickX: raw.axis[0].x,
    stickY: raw.axis[0].y,
    trigger: raw.axis[1].x
  )
