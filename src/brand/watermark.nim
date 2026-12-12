## Watermark overlay filter generation for FFmpeg
##
## This module provides watermark positioning and overlay filter string generation
## for adding logo/brand images to video output.

import std/[strformat, strutils, os, math]
import ../render/captions

type
  WatermarkPosition* = enum
    ## Position of watermark on screen
    wpTopLeft = "top-left"
    wpTopRight = "top-right"
    wpBottomLeft = "bottom-left"
    wpBottomRight = "bottom-right"
    wpCenter = "center"

proc parseWatermarkPosition*(s: string): WatermarkPosition =
  ## Parse string to WatermarkPosition enum
  ## Defaults to bottom-right for unknown values
  case s
  of "top-left":
    wpTopLeft
  of "top-right":
    wpTopRight
  of "bottom-left":
    wpBottomLeft
  of "bottom-right":
    wpBottomRight
  of "center":
    wpCenter
  else:
    wpBottomRight  # Default

proc positionExpr(position: WatermarkPosition, offsetX, offsetY: int): (string, string) =
  ## Overlay x/y expressions (W,H = main size; w,h = watermark size).
  case position
  of wpTopLeft: ($offsetX, $offsetY)
  of wpTopRight: (&"W-w-{offsetX}", $offsetY)
  of wpBottomLeft: ($offsetX, &"H-h-{offsetY}")
  of wpBottomRight: (&"W-w-{offsetX}", &"H-h-{offsetY}")
  of wpCenter: ("(W-w)/2", "(H-h)/2")

proc buildWatermarkFilter*(imagePath: string, position: WatermarkPosition, offsetX: int = 10, offsetY: int = 10, scale: float = 0.1, opacity: float = 1.0): string =
  ## Build FFmpeg overlay filter string for watermark positioning
  ## Returns empty string if imagePath is empty
  ##
  ## Examples:
  ##   - Bottom-right with opacity: [1:v]format=rgba,colorchannelmixer=aa=0.7[wm];[0:v][wm]overlay=W-w-10:H-h-10:format=auto
  ##   - Top-left full opacity: [0:v][1:v]overlay=10:10:format=auto
  if imagePath == "":
    return ""

  let (x, y) = positionExpr(position, offsetX, offsetY)

  # Build filter string
  if opacity < 1.0:
    # Apply opacity using colorchannelmixer
    result = &"[1:v]format=rgba,colorchannelmixer=aa={opacity}[wm];[0:v][wm]overlay={x}:{y}:format=auto"
  else:
    # No opacity adjustment needed
    result = &"[0:v][1:v]overlay={x}:{y}:format=auto"

proc buildWatermarkGraph*(position: WatermarkPosition, offsetX, offsetY: int,
                          scale, opacity: float, mainWidth: int): string =
  ## Full -filter_complex graph: input 0 = main video, input 1 = logo image.
  ## The logo is scaled to `scale` x main width (even pixels, at least 2);
  ## opacity is applied only when < 1.0. Output label is [v].
  var w = int(round(float(mainWidth) * scale))
  w = w - (w mod 2)
  if w < 2: w = 2
  let (x, y) = positionExpr(position, offsetX, offsetY)
  var logo = &"[1:v]scale={w}:-1,format=rgba"
  if opacity < 1.0:
    logo.add ",colorchannelmixer=aa=" & formatFloat(opacity, ffDecimal, 3)
  result = logo & &"[wm];[0:v][wm]overlay={x}:{y}:format=auto[v]"
