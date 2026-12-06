# MSQ-LiteNet v2.0 — Smart Mango Quality Inspector (Android Flutter App)

Full production Flutter project with embedded Dual-Output `msq_litenet_fp16.tflite` (Class Probabilities + Grad-CAM), On-Device Non-Mango Gatekeeper (`google_mlkit_image_labeling`), LIME Superpixel Explainability, and an Interactive Left-Right Split Comparison Slider.

## Build Release APK via GitHub Actions

1. Extract `msq_litenet_app_v2.zip`.
2. Upload/push all contents of `msq_litenet_app_v2` to your GitHub repository (or trigger **Build MSQ-LiteNet Release APK** in the **Actions** tab).
3. Download **`MSQ-LiteNet-Release-APK`** from the **Artifacts** section at the bottom of the completed workflow run.
4. Unzip and install `app-release.apk` on your Android phone.
