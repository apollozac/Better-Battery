# Spacewalk artwork

[Spacewalk.png](../Resources/Spacewalk.png) is the transparent 1254 × 1254 master from the approved B.B. astronaut illustration. The main app and its Dock helper share one copy in the main app’s Resources folder. The illustration is not the Better Battery app icon.

The renderer in [Spacewalk.swift](../Sources/BatteryBar/Spacewalk.swift) uses the original top-left coordinate grid. Keep the clear border around the astronaut: the visor, gesture pivots, and tether light all depend on the registration. The printed meter, expression, and LED are covered at runtime with the current readings. If the art changes, check the sleeve seams and the light both on and off power, and verify that a missing reading does not reveal the illustrated percentage.

## Cutout

Built-in image generation, edit mode, transparent background. Source: the selected square Spacewalk concept. Final prompt:

> Use case: background-extraction. Image 1 is the exact approved edit target. Return a high-resolution, square, transparent PNG cutout of precisely this little astronaut, with the navy blue backdrop removed. Keep every pixel of the astronaut as faithful as possible to its original. Keep exact subject size and location, camera angle, pose, scale, proportions, original glossy green face, black eye reflections, charge ring, silver metal and suit fibers, orange trim, antenna, tether and magnetic charger tip. Cut out the empty space between the boots and cable too. Opaque astronaut and cable with crisp antialiased edges. Preserve all extremities and the whole cable. No new elements. No frame, no ground, no shadows outside subject, no outline, zero background residue. Truly transparent alpha everywhere outside the astronaut and tether.
