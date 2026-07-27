import common

template checkXr*(call: untyped) =
  let res = call.int32
  if res < 0:
    if isLossCode(res):
      markXrLost()
      raise XrLostError.newException("OpenXR lost: " & $res)
    raise XrError.newException("OpenXR error: " & $res)
