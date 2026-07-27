# xr.nim - Status

Nim OpenXR library for VR. Hand-written bindings, thin wrapper over the OpenXR C API.

## What's Working

### Core Session Lifecycle
- Instance creation with OpenGL extension (`XR_KHR_opengl_enable`)
- System (HMD) discovery
- Session creation with OpenGL/GLX graphics binding
- Session state machine (idle -> ready -> synchronized -> visible -> focused -> stopping)
- Automatic `beginSession`/`endSession` on state transitions
- Retryable `initXr`: clears stale/partial state first; any mid-init failure tears down to a never-initialized module state and re-raises
- Idempotent `closeXr`: full teardown of action spaces, action set, app space, swapchains, GL FBOs/RBOs, session, and instance; safe to call twice or after loss
- Loss handling: `checkXr` raises `XrLostError` and latches `xrLost()` for `XR_ERROR_SESSION_LOST` / `XR_ERROR_INSTANCE_LOST`; `pollXrEvents` reports instance-loss and begin/end failures without raising
- Session loss recovery / reconnection via embedder policy (`closeXr` then later `initXr`)

### Rendering
- Stereo swapchain creation (one per eye)
- Swapchain format enumeration with SRGB preference (`GL_SRGB8_ALPHA8`)
- Per-eye framebuffer + depth buffer setup
- Frame lifecycle: `beginFrame` -> per-eye `beginEyeRender`/`endEyeRender` -> `endFrame`
- View (eye) pose and FOV from the runtime each frame
- Composition layer projection submission to compositor
- Stage reference space (room-scale)

### Controller Input
- Action system setup with "gameplay" action set
- Oculus Touch / Meta Quest controller interaction profile bindings
- Per-hand grip and aim poses
- Trigger (value + click), squeeze (value + click)
- Thumbstick (2D axis + click)
- A/X, B/Y buttons
- Menu button
- Haptic vibration output (apply + stop)

### Math / Converters
- OpenXR math types: `XrVector2f`, `XrVector3f`, `XrQuaternionf`, `XrPosef`, `XrFovf`
- vmath converters: `toVec2`, `toVec3`, `toQuat`, `toMat4` (and reverse)
- `XrPosef` -> `Mat4` for use with typical 3D rendering pipelines
- `XrFovf` -> `Mat4` asymmetric projection matrix (`toProjectionMat4`, OpenGL -1..1 Z)

### FFI Bindings (linux_defs.nim)
- ~45 core OpenXR C functions
- All `XrStructureType` constants verified against `openxr.h`
- Extension function loading via `xrGetInstanceProcAddr`
- X11/GLX functions for extracting OpenGL context info (`glXGetCurrentContext`, etc.)

### Build / Dev Environment
- `nix develop` via `flake.nix` (openxr-loader, vulkan-loader, X11, GLX, libuuid)
- `nimby` for Nim dependency management
- `Makefile` with `make test` (parallel unit tests) and `make integration-test`
- Unit tests for enum values, vmath converters, pose math

### Tested With
- SteamVR on Linux (X11)
- Meta Quest 3 (via SteamVR Link)
- OpenGL rendering
- Nim 2.0+

## Not Yet Implemented

### Rendering
- Quad composition layers (for UI panels in world space)
- Cylinder / equirect composition layers
- Multisampled swapchains
- Depth submission (`XR_KHR_composition_layer_depth`)
- Visibility mask (`XR_KHR_visibility_mask`)

### Input
- Additional interaction profiles (Valve Index, HTC Vive, HP Reverb, etc.)
- Hand tracking extension (`XR_EXT_hand_tracking`)
- Eye tracking extension (`XR_EXT_eye_gaze_interaction`)

### Spaces
- Local reference space (seated VR)
- View reference space (head-locked content)
- Bounded reference space
- Space velocity tracking

### Session
- Multiple simultaneous sessions
- Runtime property queries (runtime name, version)

### API Coverage
- API layer enumeration
- Extension enumeration / capability queries
- `xrResultToString` error message formatting
- Path enumeration for interaction profiles
- System property queries (max resolution, tracking capabilities)

## Session State Contract

Embedders should drive the frame loop from the pure predicates and module wrappers, not by hard-coding state enums.

### State table

| `XrSessionState` | Run frame loop (`shouldRunFrameLoop` / `xrShouldRunFrameLoop`) | Render eyes (`shouldRenderEyes` / `xrShouldRenderEyes`) | Terminal (`xrIsTerminal`) |
|---|---|---|---|
| UNKNOWN | no | no | no |
| IDLE | no | no | no |
| READY | yes | no | no |
| SYNCHRONIZED | yes | no | no |
| VISIBLE | yes | yes | no |
| FOCUSED | yes | yes | no |
| STOPPING | no | no | no |
| LOSS_PENDING | no | no | yes |
| EXITING | no | no | yes |

Sources for this table, in the OpenXR 1.1 specification, chapter **Session**, sections *Session Lifecycle* and *Session States* (`XrSessionState`):

- SYNCHRONIZED — “The application should continue running its frame loop by calling `xrWaitFrame`, `xrBeginFrame` and `xrEndFrame`, although it should avoid heavy GPU work so that other visible applications can take CPU and GPU precedence.”
- STOPPING — “Applications should exit their rendering loop and call `xrEndSession` when in this state.”
- IDLE — “Applications in this state should minimize resource consumption but continue to call `xrPollEvent` at some reasonable cadence.”

### Frame rules by state

- **SYNCHRONIZED**: keep the frame loop; submit **zero** composition layers. `XrFrameState.shouldRender` is false — do not acquire swapchain images. Spec chapter **Rendering**, section *Frame Submission*: “For any frame where `shouldRender` is `XR_FALSE`, the application should: avoid heavy GPU work for that frame, for example by not rendering its layers”, and “If no layers are provided then the display must: be cleared.”
- **VISIBLE / FOCUSED**: run the frame loop and render eyes when `shouldRender` is true.
- **IDLE / STOPPING / EXITING / LOSS_PENDING / UNKNOWN**: do **not** call `xrWaitFrame`. STOPPING is handled inside `pollXrEvents` via `xrEndSession`.

### Pacing warning

Spec chapter **Rendering**, section *Frame Synchronization*: “`xrWaitFrame` throttles the application frame loop in order to synchronize application frame submissions with the display.” That synchronization is the point of the call while the headset is on the user's face — but while the session is merely SYNCHRONIZED (headset asleep or removed) the display it is pacing against is not presenting, and runtimes throttle the call to a few Hz. Any thread that calls `beginFrame` inherits that pace.

So a real-time application — a game whose simulation runs on the same thread — must treat prolonged non-visible time as a signal to `closeXr()`, fall back to its flat (non-XR) path at full frame rate, and retry `initXr()` on a timer. Coasting through SYNCHRONIZED is correct only for an application that can afford to run at the runtime's pace.

**THIS LIBRARY NEVER EXITS THE SESSION ON ITS OWN** — it reports state via `shouldRunFrameLoop` / `shouldRenderEyes` / `xrLost` / `currentSessionState`, and the embedder owns the teardown policy.

### Loss and retry

After `xrLost()` is true, or `xrIsTerminal(currentSessionState())`, the embedder must call `closeXr()` (idempotent) and may call `initXr()` again later when a headset/runtime is available. Loss codes are `XR_ERROR_SESSION_LOST` and `XR_ERROR_INSTANCE_LOST` (`isLossCode`); instance loss also arrives as `XR_TYPE_EVENT_DATA_INSTANCE_LOSS_PENDING`.

## Out of Scope (For Now)

### Platforms
- **Windows** - no Win32/D3D graphics binding
- **macOS** - no Metal graphics binding (OpenXR support limited on macOS anyway)
- **Android** - no Android/OpenGLES or Vulkan graphics binding
- **WebXR** - planned for the future, but a completely separate API (not OpenXR)

### Graphics APIs
- **Vulkan** - only OpenGL is supported; Vulkan binding would be a separate graphics binding type
- **Direct3D 11/12** - Windows only

### Advanced Features
- Passthrough / mixed reality (`XR_FB_passthrough`, `XR_META_passthrough`)
- Scene understanding / spatial anchors
- Body tracking / face tracking
- Overlay / companion window rendering
- Performance profiling extensions
- Foveated rendering
- Controller model rendering (`XR_MSFT_controller_model`)

### Tooling
- Auto-generated bindings from `openxr.h` (hand-written by design)
- OpenXR validation layer integration
- Runtime switching (currently assumes SteamVR is the active runtime)
