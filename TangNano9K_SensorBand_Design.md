# Tang Nano 9K sensor wristband — layout specification

This is a first-pass layout for a wrist-worn prototype. Dimensions are in millimeters. The Solid Edge file `TangNano9K_SensorBand.par` is currently a footprint sketch draft; it is not yet a finished solid enclosure.

## Proposed envelope

- Electronics pod: **88 × 42 × 14** overall, rounded corners R5, with 2 mm nominal walls.
- Strap: **25** wide × **3.2** thick, adjustable from approximately **150–220** wrist circumference. Use a curved cuff radius matched to the wearer's measured wrist; do not assume a universal fit.
- Pod underside: shallow curved surface matching the cuff, with a flat local seat around the optical sensor.
- Keep the optical window and skin contact surface flush; use a dark, opaque gasket around the PPG window to block ambient light.

## Board and sensor zones

| Zone | Reserved space | Placement and access |
|---|---:|---|
| Tang Nano 9K | 74 × 30 × 5.5 | Centered in the top pod pocket, with the USB end facing the pod's short end. Provide side openings at the actual connector locations and leave room above components. Sipeed's dimensional drawing lists the board at roughly 70 mm long and up to 26 mm wide. |
| MPU module | 24 × 20 × 5 | Separate top-side pocket beside the Tang board's non-connector end; place the module near the pod centerline and orient its axes along the strap. Confirm the pocket against the exact breakout; common GY-521 boards are about 21.2 × 16.4 mm excluding pins. |
| PPG module | 20 × 18 × 4 | On the skin-facing underside, centered under the wrist. Add a 12 × 12 optical window (adjust to the sensor's active area), with no opaque plastic across the LEDs or photodiode. Route a narrow cable channel to the electronics pocket. |

## Solid Edge construction targets

1. Create a pod body with the 88 × 42 mm rounded outer profile and 14 mm maximum height.
2. Add the Tang Nano pocket (74 × 30 mm) and connector openings based on the exact board revision.
3. Add the MPU pocket (24 × 20 mm) and two small tie-down slots or screw bosses only after measuring the exact module hole pattern.
4. Cut the PPG underside seat and optical window; keep its optical face directed toward skin.
5. Add strap attachment slots at both short ends, sized for a 25 mm strap and a 0.5 mm print clearance.
6. Add a removable lid or strap-retained cover so the development board can be removed for programming.

## Fit checks before printing

- Measure the actual Tang Nano, PPG breakout, and MPU breakout, including pin headers, solder joints, USB plug, and any wires. Add at least 0.5 mm side clearance and 1 mm height clearance around measured parts.
- Confirm the Tang Nano connector openings against the board's exact revision. Do not infer connector positions from the outside dimensions alone.
- Check sensor contact pressure and skin comfort with a non-powered print first. The PPG sensor should contact skin without a sharp edge or excessive strap pressure.

## References

- [Sipeed Tang Nano 9K dimensional drawing](https://dl.sipeed.com/fileList/TANG/Nano%209K/4_Dimensional_drawing/Tang_Nano_9K_3672_size.pdf)
- [Typical GY-521 module dimensions](https://99tech.com.au/product/sens-gy521/)
