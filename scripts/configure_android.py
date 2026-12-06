#!/usr/bin/env python3
"""
Configure the generated Android project for MSQ LiteNet App v2.

This script runs after `flutter create --platforms=android .` in CI/CD or local
builds to ensure:
1. `minSdk` is set to at least 21 (required by TensorFlow Lite & image plugins).
2. `.tflite` and `.lite` model assets are uncompressed (`noCompress`) so
   TFLite Interpreter can memory-map `assets/models/msq_litenet_fp16.tflite`.
3. ProGuard/R8 rules preserve TensorFlow Lite native bindings in release builds.
4. `AndroidManifest.xml` declares camera/gallery permissions and sets the app
   display label to "MSQ LiteNet".
5. `gradle.properties` allocates enough JVM heap memory for smooth CI builds.
"""

from pathlib import Path
import re
import sys


ANDROID_DIR = Path("android")
APP_DIR = ANDROID_DIR / "app"
BUILD_GRADLE_KTS = APP_DIR / "build.gradle.kts"
BUILD_GRADLE_GROOVY = APP_DIR / "build.gradle"
MANIFEST_PATH = APP_DIR / "src" / "main" / "AndroidManifest.xml"
PROGUARD_PATH = APP_DIR / "proguard-rules.pro"
GRADLE_PROPERTIES_PATH = ANDROID_DIR / "gradle.properties"


def configure_kotlin_gradle(gradle_path: Path) -> None:
    """Update android/app/build.gradle.kts for TFLite compatibility."""
    text = gradle_path.read_text(encoding="utf-8")

    # Ensure minSdk is set to 21 (replaces flutter.minSdkVersion or lower numbers)
    text = re.sub(r"minSdk\s*=\s*[^\r\n]+", "minSdk = 21", text)

    # Prevent Android Asset Packaging Tool from compressing .tflite model files
    if "noCompress" not in text:
        no_compress_block = (
            "\n    androidResources {\n"
            '        noCompress += listOf("tflite", "lite")\n'
            "    }\n"
        )
        # Insert inside the top-level `android {` block
        text = re.sub(
            r"(android\s*\{)",
            r"\1" + no_compress_block,
            text,
            count=1,
        )

    # Ensure release build does not strip TFLite JNI classes
    if "isMinifyEnabled" not in text and "release {" in text:
        release_flags = (
            "release {\n"
            "            isMinifyEnabled = false\n"
            "            isShrinkResources = false\n"
        )
        text = text.replace("release {\n", release_flags, 1)

    gradle_path.write_text(text, encoding="utf-8")
    print(f"[OK] Updated Kotlin Gradle config: {gradle_path}")


def configure_groovy_gradle(gradle_path: Path) -> None:
    """Update android/app/build.gradle (Groovy DSL fallback) for TFLite."""
    text = gradle_path.read_text(encoding="utf-8")

    # Support both `minSdkVersion` and `minSdk` syntaxes in Groovy Gradle
    text = re.sub(r"minSdkVersion\s+[^\r\n]+", "minSdkVersion 21", text)
    text = re.sub(r"minSdk\s+[^\r\n]+", "minSdk 21", text)

    # Prevent compression of .tflite assets
    if "noCompress" not in text:
        aapt_block = (
            "\n    aaptOptions {\n"
            "        noCompress 'tflite'\n"
            "        noCompress 'lite'\n"
            "    }\n"
        )
        text = re.sub(
            r"(android\s*\{)",
            r"\1" + aapt_block,
            text,
            count=1,
        )

    gradle_path.write_text(text, encoding="utf-8")
    print(f"[OK] Updated Groovy Gradle config: {gradle_path}")


def write_proguard_rules(proguard_path: Path) -> None:
    """Create ProGuard keep rules for TensorFlow Lite classes."""
    rules = (
        "# Keep TensorFlow Lite classes and native JNI methods\n"
        "-keep class org.tensorflow.lite.** { *; }\n"
        "-keepclassmembers class org.tensorflow.lite.** { *; }\n"
        "-dontwarn org.tensorflow.lite.**\n"
    )
    proguard_path.write_text(rules, encoding="utf-8")
    print(f"[OK] Wrote ProGuard rules: {proguard_path}")


def configure_manifest(manifest_path: Path) -> None:
    """Add camera/storage permissions and update app label in AndroidManifest.xml."""
    if not manifest_path.exists():
        print(f"[WARN] Manifest not found at {manifest_path}, skipping.")
        return

    text = manifest_path.read_text(encoding="utf-8")

    permissions = [
        '<uses-permission android:name="android.permission.CAMERA" />',
        '<uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32" />',
        '<uses-permission android:name="android.permission.READ_MEDIA_IMAGES" />',
        '<uses-permission android:name="android.permission.INTERNET" />',
        '<uses-feature android:name="android.hardware.camera" android:required="false" />',
    ]

    missing_tags = [
        perm for perm in permissions if perm.split('"')[1] not in text
    ]

    if missing_tags:
        insertion = "\n    ".join(missing_tags) + "\n\n    <application"
        text = text.replace("<application", insertion, 1)

    # Update application label to a clean user-facing name
    text = re.sub(
        r'android:label="[^"]*"',
        'android:label="MSQ LiteNet"',
        text,
        count=1,
    )

    manifest_path.write_text(text, encoding="utf-8")
    print(f"[OK] Updated AndroidManifest.xml: {manifest_path}")


def configure_gradle_properties(props_path: Path) -> None:
    """Ensure sufficient JVM memory is allocated for Gradle builds."""
    if not props_path.exists():
        return

    text = props_path.read_text(encoding="utf-8")
    if "org.gradle.jvmargs" in text:
        text = re.sub(
            r"org\.gradle\.jvmargs=[^\r\n]+",
            "org.gradle.jvmargs=-Xmx4G -XX:MaxMetaspaceSize=2G -XX:+HeapDumpOnOutOfMemoryError",
            text,
        )
    else:
        text += (
            "\norg.gradle.jvmargs=-Xmx4G -XX:MaxMetaspaceSize=2G "
            "-XX:+HeapDumpOnOutOfMemoryError\n"
        )

    props_path.write_text(text, encoding="utf-8")
    print(f"[OK] Updated gradle.properties: {props_path}")


def main() -> int:
    """Run all Android project configuration steps."""
    if not ANDROID_DIR.exists():
        print(
            "[ERROR] 'android/' directory does not exist. "
            "Run 'flutter create --platforms=android .' first.",
            file=sys.stderr,
        )
        return 1

    if BUILD_GRADLE_KTS.exists():
        configure_kotlin_gradle(BUILD_GRADLE_KTS)
    elif BUILD_GRADLE_GROOVY.exists():
        configure_groovy_gradle(BUILD_GRADLE_GROOVY)
    else:
        print(
            "[ERROR] Neither build.gradle.kts nor build.gradle found in android/app/.",
            file=sys.stderr,
        )
        return 1

    write_proguard_rules(PROGUARD_PATH)
    configure_manifest(MANIFEST_PATH)
    configure_gradle_properties(GRADLE_PROPERTIES_PATH)

    print("[SUCCESS] Android configuration completed successfully.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
