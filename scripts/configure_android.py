import re
from pathlib import Path


def configure_manifest() -> None:
    manifest_path = Path("android/app/src/main/AndroidManifest.xml")
    if not manifest_path.exists():
        print(f"Skipping: {manifest_path} not found.")
        return

    text = manifest_path.read_text(encoding="utf-8")

    permissions = [
        '<uses-permission android:name="android.permission.CAMERA" />',
        '<uses-feature android:name="android.hardware.camera" android:required="false" />',
    ]

    for perm in permissions:
        if perm not in text:
            text = text.replace("<application", f"    {perm}\n\n    <application", 1)

    manifest_path.write_text(text, encoding="utf-8")
    print("Updated AndroidManifest.xml successfully.")


def configure_app_gradle() -> None:
    kts_path = Path("android/app/build.gradle.kts")
    groovy_path = Path("android/app/build.gradle")

    if kts_path.exists():
        text = kts_path.read_text(encoding="utf-8")

        # Set minSdk = 26 (required for TFLite / ML Kit)
        if re.search(r"minSdk\s*=\s*[^\n]+", text):
            text = re.sub(r"minSdk\s*=\s*[^\n]+", "minSdk = 26", text)
        elif re.search(r"minSdkVersion\s*=\s*[^\n]+", text):
            text = re.sub(r"minSdkVersion\s*=\s*[^\n]+", "minSdkVersion = 26", text)

        # Prevent compression of .tflite model files and disable R8 shrinking in release
        extra_android_config = """
    androidResources {
        noCompress += listOf("tflite", "lite")
    }
"""
        if "noCompress" not in text and "android {" in text:
            text = text.replace("android {", f"android {{{extra_android_config}", 1)

        if "buildTypes {" in text and "isMinifyEnabled" not in text:
            text = re.sub(
                r"(release\s*\{)",
                r"\1\n            isMinifyEnabled = false\n            isShrinkResources = false",
                text,
                count=1,
            )

        kts_path.write_text(text, encoding="utf-8")
        print("Updated android/app/build.gradle.kts successfully.")

    elif groovy_path.exists():
        text = groovy_path.read_text(encoding="utf-8")

        if re.search(r"minSdkVersion\s+[^\n]+", text):
            text = re.sub(r"minSdkVersion\s+[^\n]+", "minSdkVersion 26", text)
        elif re.search(r"minSdk\s+[^\n]+", text):
            text = re.sub(r"minSdk\s+[^\n]+", "minSdk 26", text)

        if "noCompress" not in text and "android {" in text:
            text = text.replace(
                "android {",
                'android {\n    aaptOptions {\n        noCompress "tflite", "lite"\n    }\n',
                1,
            )

        groovy_path.write_text(text, encoding="utf-8")
        print("Updated android/app/build.gradle successfully.")
    else:
        print("Warning: Neither build.gradle.kts nor build.gradle found in android/app/.")


def configure_plugin_jvm_targets() -> None:
    kts_path = Path("android/build.gradle.kts")
    groovy_path = Path("android/build.gradle")

    if kts_path.exists():
        text = kts_path.read_text(encoding="utf-8")
        marker = "// MSQ_LITE_JVM_TARGET_CONFIG"

        if marker not in text:
            jvm_block = f"""
{marker}
subprojects {{
    tasks.withType<JavaCompile>().configureEach {{
        sourceCompatibility = JavaVersion.VERSION_17.toString()
        targetCompatibility = JavaVersion.VERSION_17.toString()
    }}
    tasks.configureEach {{
        if (name.contains("Kotlin", ignoreCase = true)) {{
            try {{
                val getKotlinOptions = this::class.java.getMethod("getKotlinOptions")
                val kotlinOptions = getKotlinOptions.invoke(this)
                val setJvmTarget = kotlinOptions::class.java.getMethod("setJvmTarget", String::class.java)
                setJvmTarget.invoke(kotlinOptions, "17")
            }} catch (_: Exception) {{
            }}
        }}
    }}
}}
"""
            text = text.rstrip() + "\n" + jvm_block
            kts_path.write_text(text, encoding="utf-8")
            print("Configured plugin JVM targets (Java 17) in android/build.gradle.kts.")

    elif groovy_path.exists():
        text = groovy_path.read_text(encoding="utf-8")
        marker = "// MSQ_LITE_JVM_TARGET_CONFIG"

        if marker not in text:
            jvm_block = f"""
{marker}
subprojects {{
    tasks.withType(JavaCompile).configureEach {{
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }}
    tasks.configureEach {{ task ->
        if (task.name.toLowerCase().contains("kotlin")) {{
            try {{
                task.kotlinOptions.jvmTarget = "17"
            }} catch (Exception ignored) {{
            }}
        }}
    }}
}}
"""
            text = text.rstrip() + "\n" + jvm_block
            groovy_path.write_text(text, encoding="utf-8")
            print("Configured plugin JVM targets (Java 17) in android/build.gradle.")


if __name__ == "__main__":
    configure_manifest()
    configure_app_gradle()
    configure_plugin_jvm_targets()
    print("Android configuration completed.")
