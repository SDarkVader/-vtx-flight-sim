# Native joystick acceptance

## Offline verification

The Meridian R09 probes passed with synthetic input in isolated Godot profiles. The input probe ran 208 checks, including the opt-in joystick cases. Vehicle steering, cockpit controller, road vehicle controls and Meridian manual controls also passed. The Phantom controller bridge sent 18 synthetic HTTP actions through the solver with engineering recording on and with recording off.

## Physical devices pending

On 16 December, the Godot 4.7.2 Windows driver reported an unmapped 06A3:0502 controller and a mapped vJoy device. Neither identified itself as Xbox. Verify the physical identity, travel and neutral positions before using either profile.

## Selection and profiles

Start with the existing keyboard and automatic mapped Xbox controls. In Controls, choose Xbox / joystick. Select a detected non-Xbox device explicitly. A fresh device has no assignments. Observe raw numbers, move each intended control separately, assign only known axes and buttons, and invert where required. Lift up and down are independent rate channels. A physical lever with a positive released endpoint may need inversion. No absolute throttle, twist axis or button order is assumed.

Release controls, set neutral and confirm that each assigned input returns to zero. Save the joystick profile explicitly. After closing Options, centre controls and arm through the controller button, the arm key or the assigned arm switch. Device selection lasts only for the session. Disconnecting requires selection again. The Xbox and keyboard configuration files stay separate.

The profile key uses the device GUID, reported names and vendor/product information. These may identify a model without distinguishing identical units. If connected devices share that identity, the game refuses profile save and load. Check channel assignments whenever swapping identical hardware.

## Repeatable checks

1. In an approved isolated profile, run `tests/native_flight_input.gd` including `check_opt_in_joystick`. Confirm duplicate channel rejection, unassigned inputs, deflected capture refusal, reversal, simultaneous keyboard and analogue input, assigned button dispatch, focus loss and reconnect.
2. Confirm a physical joystick appears in Godot. Record its identity, exposed axes, raw range and neutral, polarity, dead zones, exponent, smallest observable step and button edges. Do this separately for Xbox. Check the actual Options layout on narrow screens.
3. Verify per-device save and reload, swapped identities, unreadable or malformed configuration, duplicate devices, cold restart, controller removal while deflected, held B cancellation and deliberate centred rearming. Check that the Xbox calibration and keyboard files remain unchanged throughout.
4. Follow the assigned channels through each vehicle's manual gate, accepted sequence and measured response. Include pause, Options, live takeover, rejected commands, stale feedback, cockpit edits, opposing inputs and reactivation. A passing synthetic fixture does not qualify a physical controller.
