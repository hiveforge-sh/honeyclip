import std/[strutils, strformat]
import ../log
import ./fun

proc parseMargin*(val: string): (PackedInt, PackedInt) =
  var vals = val.strip().split(",")
  if vals.len == 1:
    vals.add vals[0]
  if vals.len != 2:
    error "--margin has too many arguments."
  if "end" in vals:
    error "Invalid number: 'end'"
  if "start" in vals:
    error "Invalid number: 'start'"
  return (parseTime(vals[0]), parseTime(vals[1]))

proc parseActions*(val: string): seq[Action] =
  try:
    let parts = val.strip().split(",")

    for part in parts:
      let trimmedPart = part.strip()

      if trimmedPart == "nil":
        discard
      elif trimmedPart == "cut":
        result.add Action(kind: actCut)
      elif trimmedPart.startsWith("speed:"):
        try:
          let value = parseFloat(trimmedPart[6 ..< trimmedPart.len])
          result.add Action(kind: actSpeed, val: value)
        except ValueError:
          error &"Invalid speed value in action: {trimmedPart}"
      elif trimmedPart.startsWith("varispeed:"):
        try:
          let value = parseFloat(trimmedPart[10 ..< trimmedPart.len])
          result.add Action(kind: actVarispeed, val: value)
        except ValueError:
          error &"Invalid varispeed value in action: {trimmedPart}"
      elif trimmedPart.startsWith("volume:"):
        try:
          let value = parseFloat(trimmedPart[7 ..< trimmedPart.len])
          result.add Action(kind: actVolume, val: value)
        except ValueError:
          error &"Invalid volume value in action: {trimmedPart}"
      else:
        error &"Invalid action: {trimmedPart}"
  except ValueError as e:
    error &"Error parsing actions '{val}': {e.msg}"
