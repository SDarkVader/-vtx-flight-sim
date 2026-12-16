# Native joystick acceptance · pending

The joystick changes after c972490 have had source review and Git whitespace checks only. No modified game, input fixture, device calibration, controller profile write, Godot import or installer was run. The earlier 177 injected checks and Road control probe covered only the unchanged R07 baseline. Windows device enumeration is separate from Godot recognition. The PC Line Tournament Pro and Xbox remain physically unverified.

## Selection and profiles

Start with the existing keyboard and automatic mapped Xbox controls. In Controls, choose Xbox / joystick. Select a detected non-Xbox device explicitly. A fresh device has no assignments. Observe raw numbers, move each intended control separately, assign only known axes and buttons, and invert where required. Lift up and down are independent rate channels. A physical lever with a positive released endpoint may need inversion. No absolute throttle, twist axis or button order is assumed.

Release controls, set neutral and confirm that each assigned input returns to zero. Save the joystick profile explicitly. After closing Options, centre controls and arm through the controller button, the arm key or the assigned arm switch. Device selection lasts only for the session. Disconnecting requires selection again. The Xbox and keyboard configuration files stay separate.

The profile key uses the device GUID, reported names and vendor/product information. These may identify a model without distinguishing identical units. If connected devices share that identity, the game refuses profile save and load. Check channel assignments whenever swapping identical hardware.

## Deferred verification

1. In an approved isolated profile, run `tests/native_flight_input.gd` including `check_opt_in_joystick`. Confirm duplicate channel rejection, unassigned inputs, deflected capture refusal, reversal, simultaneous keyboard and analogue input, assigned button dispatch, focus loss and reconnect.
2. Confirm a physical joystick appears in Godot. Record its identity, exposed axes, raw range and neutral, polarity, dead zones, exponent, smallest observable step and button edges. Do this separately for Xbox. Check the actual Options layout on narrow screens.
3. Verify per-device save and reload, swapped identities, unreadable or malformed configuration, duplicate devices, cold restart, controller removal while deflected, held B cancellation and deliberate centred rearming. Check that the Xbox calibration and keyboard files remain unchanged throughout.
4. Follow the assigned channels through each vehicle's manual gate, accepted sequence and measured response. Include pause, Options, live takeover, rejected commands, stale feedback, cockpit edits, opposing inputs and reactivation. A passing synthetic fixture does not qualify a physical controller.
