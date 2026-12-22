# BTO — Smart Assistive Navigation Cane

An assistive smart navigation system for visually impaired users, developed in **Flutter** and **Arduino** as part of the Robotics course term project at **Kayseri Üniversitesi** (Computer Engineering Department).

The system combines real-time ultrasonic distance measurement over Bluetooth (`HC-06`) with on-device object detection (`YOLOv8` / `TFLite`), directional text-to-speech (`TTS`) voice guidance, haptic feedback, and physical phone volume-button controls.

---

## Features

- **On-Device Object Detection (`VisionService`)**: Runs a custom TensorFlow Lite model (`assets/models/best.tflite`) in a background Dart isolate to keep the UI responsive.
  - Detects 6 classes: `Chair`, `Motorcycle`, `People`, `Table`, `Vehicle`, `door`.
  - Uses high-resolution JPEG capture with automatic upright orientation baking (`img.bakeOrientation`).
  - Automatically enables the camera torch in low-light environments (`meanLuma < 35`).
  - Estimates horizontal direction (`on your left`, `directly ahead`, `on your right`) from bounding-box centers.
- **Ultrasonic Distance Sensing (Bluetooth `HC-06` / `HC-05`)**: Continuously reads `DIST:<cm>` serial packets from an Arduino `HC-SR04` sensor, auto-reconnects if dropped, and triggers haptic vibration + urgent voice warnings when an obstacle is within `70 cm`.
- **Approach & System Watchdog (`NavigationWatchdog`)**: Tracks a sliding window of distance readings to detect rapidly approaching objects and monitors phone battery level (`< 15%` low-battery voice alert).
- **Hands-Free Physical Button Controls (`VoiceAndButtonService`)**: Intercepts Android hardware volume keys via a Kotlin `MethodChannel` (`bto/hardware_buttons`):
  - **Volume Up (single press):** Trigger camera scene scan.
  - **Volume Down (single press):** Speak current ultrasonic distance.
  - **Volume Up (long press):** Increase TTS voice volume (`+20%`).
  - **Volume Down (long press):** Decrease TTS voice volume (`-20%`).
- **Clean, Accessible UI**: Full-screen camera preview with zero text overlays and minimal icon-only controls (`Voice -`, Bluetooth reconnect, `Voice +`) at the bottom.
- **3D-Printable Enclosure**: Includes a parametric **OpenSCAD** clip-on mount design to attach the `HC-SR04` ultrasonic sensor and electronics to a standard white cane.

---

## Project Structure

```text
bto/
├──caneproje.ino    #this is arduino code
├── android/app/src/main/kotlin/com/example/bto/
│   └── MainActivity.kt               # Hardware volume button MethodChannel
├── assets/models/
│   ├── best.tflite                   # Custom YOLOv8/v12 TFLite model
│   └── labels.txt                    # Class labels
├── lib/
│   ├── main.dart                     # App entry, Bluetooth HC-06 & minimal UI
│   └── services/
│       ├── vision_service.dart       # Background isolate TFLite inference + auto-torch
│       ├── navigation_watchdog.dart  # Approach velocity, battery & BT watchdog
│       └── voice_and_button_service.dart # TTS volume/speed & button handlers
├── test/
│   └── widget_test.dart              # Widget smoke test
└── pubspec.yaml                      # Dependencies & model asset declarations
