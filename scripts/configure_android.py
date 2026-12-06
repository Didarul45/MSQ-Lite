import json
import re
from pathlib import Path
from urllib.parse import urlparse, unquote

manifest_path = Path("android/app/src/main/AndroidManifest.xml")
if manifest_path.exists():
    text = manifest_path.read_text(encoding="utf-8")
    perms = [
        '<uses-permission android:name="android.permission.CAMERA"/>',
        '<uses-permission android:name="android.permission.INTERNET"/>',
    ]
    for p in perms:
        if p not in text:
            text = text.replace("<application", f"    {p}\n    <application", 1)
    text = re.sub(r'android:label="[^"]*"', 'android:label="MSQ-LiteNet"', text, count=1)
    manifest_path.write_text(text, encoding="utf-8")

kts_path = Path("android/app/build.gradle.kts")
groovy_path = Path("android/app/build.gradle")

if kts_path.exists():
    text = kts_path.read_text(encoding="utf-8")
    text = re.sub(r"minSdk\s*=\s*[^
]+", "minSdk = 26", text)
    if "noCompress" not in text:
        block = (
            '\n    androidResources {\n'
            '        noCompress += listOf("tflite", "lite")\n'
            '    }\n'
            '    lint {\n'
            '        checkReleaseBuilds = false\n'
            '        abortOnError = false\n'
            '    }\n'
        )
        text = text.replace("defaultConfig {", block + "    defaultConfig {", 1)
    kts_path.write_text(text, encoding="utf-8")
elif groovy_path.exists():
    text = groovy_path.read_text(encoding="utf-8")
    text = re.sub(r"minSdk\s*=?\s*[^
]+", "minSdk = 26", text)
    text = re.sub(r"minSdkVersion\s+[^
]+", "minSdkVersion 26", text)
    if "noCompress" not in text:
        block = (
            "\n    aaptOptions {\n"
            "        noCompress 'tflite'\n"
            "        noCompress 'lite'\n"
            "    }\n"
            "    lint {\n"
            "        checkReleaseBuilds false\n"
            "        abortOnError false\n"
            "    }\n"
        )
        text = text.replace("defaultConfig {", block + "    defaultConfig {", 1)
    groovy_path.write_text(text, encoding="utf-8")

gradle_props = Path("android/gradle.properties")
if gradle_props.exists():
    props_text = gradle_props.read_text(encoding="utf-8")
    if "kotlin.jvm.target.validation.mode" not in props_text:
        props_text += "\nkotlin.jvm.target.validation.mode=warning\n"
        gradle_props.write_text(props_text, encoding="utf-8")

pkg_cfg = Path(".dart_tool/package_config.json")
if pkg_cfg.exists():
    data = json.loads(pkg_cfg.read_text(encoding="utf-8"))
    for pkg in data.get("packages", []):
        root_uri = pkg.get("rootUri", "")
        if root_uri.startswith("file://"):
            pkg_dir = Path(unquote(urlparse(root_uri).path))
            for gfile in [pkg_dir / "android/build.gradle", pkg_dir / "android/build.gradle.kts"]:
                if gfile.exists():
                    gtext = gfile.read_text(encoding="utf-8")
                    updated = re.sub(r"JavaVersion\.VERSION_(1_8|11)", "JavaVersion.VERSION_17", gtext)
                    updated = re.sub(r'jvmTarget\s*=\s*["\'](1\.8|11)["\']', 'jvmTarget = "17"', updated)
                    if updated != gtext:
                        gfile.write_text(updated, encoding="utf-8")
                        print(f"Aligned JVM target to 17 in {gfile}")
