#!/usr/bin/env python3
"""Configure the generated Android project for the MSQ-LiteNet Flutter app.

Run this script from the Flutter project root, after `flutter create` and
`flutter pub get` have completed.
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path
from urllib.parse import unquote, urlparse


APP_LABEL = "MSQ-LiteNet"
MIN_ANDROID_SDK = 26
REQUIRED_PERMISSIONS = (
    "android.permission.CAMERA",
    "android.permission.INTERNET",
)


def write_if_changed(path: Path, new_text: str) -> bool:
    """Write text only when it differs, avoiding unnecessary file changes."""
    old_text = path.read_text(encoding="utf-8") if path.exists() else None
    if old_text == new_text:
        return False

    with path.open("w", encoding="utf-8", newline="") as file:
        file.write(new_text)
    print(f"Updated: {path}")
    return True


def ensure_manifest(project_root: Path) -> None:
    manifest_path = project_root / "android/app/src/main/AndroidManifest.xml"
    if not manifest_path.exists():
        print(f"Skipped: {manifest_path} (not found)")
        return

    text = manifest_path.read_text(encoding="utf-8")
    newline = "\r\n" if "\r\n" in text else "\n"

    # Insert missing permissions immediately before the <application> element.
    missing_permissions = []
    for permission in REQUIRED_PERMISSIONS:
        permission_pattern = re.compile(
            r"<uses-permission\b[^>]*\bandroid:name\s*=\s*(['\"])"
            + re.escape(permission)
            + r"\1[^>]*>",
            flags=re.DOTALL,
        )
        if not permission_pattern.search(text):
            missing_permissions.append(permission)

    application_match = re.search(r"<application\b", text)
    if missing_permissions:
        if application_match is None:
            raise RuntimeError(
                f"Could not find an <application> element in {manifest_path}."
            )

        line_start = text.rfind("\n", 0, application_match.start()) + 1
        indent_match = re.match(r"[ \t]*", text[line_start:application_match.start()])
        indent = indent_match.group(0) if indent_match else "    "
        permission_lines = "".join(
            f'{indent}<uses-permission android:name="{permission}"/>{newline}'
            for permission in missing_permissions
        )
        text = text[:line_start] + permission_lines + text[line_start:]

    # Set the application label. Add the attribute if the generated manifest
    # does not already define one.
    application_match = re.search(r"<application\b[^>]*>", text, flags=re.DOTALL)
    if application_match is None:
        raise RuntimeError(
            f"Could not find the opening <application> tag in {manifest_path}."
        )

    application_tag = application_match.group(0)
    label_pattern = re.compile(r"(\bandroid:label\s*=\s*)(['\"]).*?\2", re.DOTALL)
    if label_pattern.search(application_tag):
        updated_tag = label_pattern.sub(
            lambda match: f'{match.group(1)}"{APP_LABEL}"',
            application_tag,
            count=1,
        )
    else:
        closing_index = application_tag.rfind(">")
        updated_tag = (
            application_tag[:closing_index]
            + f' android:label="{APP_LABEL}"'
            + application_tag[closing_index:]
        )

    text = text[: application_match.start()] + updated_tag + text[application_match.end() :]
    write_if_changed(manifest_path, text)


def set_min_sdk(gradle_text: str, *, kotlin_dsl: bool) -> str:
    """Set minSdk/minSdkVersion to the app's required API level."""
    sdk_pattern = re.compile(
        r"^(?P<indent>[ \t]*)(?P<key>minSdkVersion|minSdk)\b"
        r"(?P<separator>[ \t]*(?:=[ \t]*)?)[^\r\n]*$",
        flags=re.MULTILINE,
    )

    def replace_sdk(match: re.Match[str]) -> str:
        indent = match.group("indent")
        key = match.group("key")
        if not kotlin_dsl and key == "minSdkVersion":
            return f"{indent}minSdkVersion {MIN_ANDROID_SDK}"
        return f"{indent}minSdk = {MIN_ANDROID_SDK}"

    updated_text, replacements = sdk_pattern.subn(replace_sdk, gradle_text, count=1)
    if replacements:
        return updated_text

    # If the generated Gradle file has no explicit minSdk declaration, add one
    # inside defaultConfig rather than silently leaving Flutter's default.
    default_config = re.search(
        r"^(?P<indent>[ \t]*)defaultConfig\s*\{[^\r\n]*$",
        updated_text,
        flags=re.MULTILINE,
    )
    if default_config is None:
        raise RuntimeError("Could not find a defaultConfig block in the app Gradle file.")

    child_indent = default_config.group("indent") + "    "
    insertion_point = default_config.end()
    return (
        updated_text[:insertion_point]
        + f"\n{child_indent}minSdk = {MIN_ANDROID_SDK}"
        + updated_text[insertion_point:]
    )


def add_android_blocks(gradle_text: str, *, kotlin_dsl: bool) -> str:
    """Ensure model compression and non-blocking lint settings are present."""
    blocks: list[str] = []

    has_no_compress = re.search(r"\bnoCompress\b", gradle_text) is not None
    has_lint_block = re.search(
        r"^[ \t]*lint\s*\{", gradle_text, flags=re.MULTILINE
    ) is not None

    if kotlin_dsl:
        if not has_no_compress:
            blocks.extend(
                [
                    "androidResources {",
                    '    noCompress += listOf("tflite", "lite")',
                    "}",
                ]
            )
        if not has_lint_block:
            blocks.extend(
                [
                    "lint {",
                    "    checkReleaseBuilds = false",
                    "    abortOnError = false",
                    "}",
                ]
            )
    else:
        if not has_no_compress:
            blocks.extend(
                [
                    "aaptOptions {",
                    "    noCompress 'tflite'",
                    "    noCompress 'lite'",
                    "}",
                ]
            )
        if not has_lint_block:
            blocks.extend(
                [
                    "lint {",
                    "    checkReleaseBuilds false",
                    "    abortOnError false",
                    "}",
                ]
            )

    if not blocks:
        return gradle_text

    # Insert at Android DSL scope, immediately before defaultConfig.
    default_config = re.search(
        r"^(?P<indent>[ \t]*)defaultConfig\s*\{",
        gradle_text,
        flags=re.MULTILINE,
    )
    if default_config is None:
        raise RuntimeError("Could not find defaultConfig to insert Android settings.")

    base_indent = default_config.group("indent")
    indented_blocks = []
    for line in blocks:
        if line in ("androidResources {", "aaptOptions {", "lint {") or line == "}":
            indented_blocks.append(base_indent + line)
        else:
            indented_blocks.append(base_indent + "    " + line.lstrip())

    insertion = "\n" + "\n".join(indented_blocks) + "\n"
    return gradle_text[: default_config.start()] + insertion + gradle_text[default_config.start() :]


def configure_app_gradle(project_root: Path) -> None:
    kts_path = project_root / "android/app/build.gradle.kts"
    groovy_path = project_root / "android/app/build.gradle"

    if kts_path.exists():
        gradle_path = kts_path
        kotlin_dsl = True
    elif groovy_path.exists():
        gradle_path = groovy_path
        kotlin_dsl = False
    else:
        print("Skipped: Android app Gradle file not found.")
        return

    text = gradle_path.read_text(encoding="utf-8")
    text = set_min_sdk(text, kotlin_dsl=kotlin_dsl)
    text = add_android_blocks(text, kotlin_dsl=kotlin_dsl)
    write_if_changed(gradle_path, text)


def ensure_gradle_property(project_root: Path) -> None:
    properties_path = project_root / "android/gradle.properties"
    if not properties_path.exists():
        print(f"Skipped: {properties_path} (not found)")
        return

    text = properties_path.read_text(encoding="utf-8")
    property_pattern = re.compile(
        r"^[ \t]*kotlin\.jvm\.target\.validation\.mode\s*=",
        flags=re.MULTILINE,
    )
    if property_pattern.search(text):
        return

    if text and not text.endswith(("\n", "\r")):
        text += "\n"
    text += "kotlin.jvm.target.validation.mode=warning\n"
    write_if_changed(properties_path, text)


def package_root_from_uri(root_uri: str, package_config_dir: Path) -> Path | None:
    """Resolve a Dart package_config rootUri on Windows or Unix."""
    parsed = urlparse(root_uri)

    if parsed.scheme == "file":
        raw_path = unquote(parsed.path)
        # file:///C:/... is emitted by some Dart/Windows environments.
        if sys.platform == "win32" and re.match(r"^/[A-Za-z]:", raw_path):
            raw_path = raw_path[1:]
        return Path(raw_path)

    if parsed.scheme:
        # Unsupported URI schemes are not local filesystem paths.
        return None

    return (package_config_dir / unquote(root_uri)).resolve()


def align_plugin_gradle_targets(project_root: Path) -> None:
    package_config_path = project_root / ".dart_tool/package_config.json"
    if not package_config_path.exists():
        print(f"Skipped plugin JVM alignment: {package_config_path} (not found)")
        return

    try:
        data = json.loads(package_config_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as error:
        raise RuntimeError(
            f"Invalid JSON in {package_config_path}: {error}"
        ) from error

    packages = data.get("packages", [])
    changed_files = 0

    for package in packages:
        root_uri = package.get("rootUri", "")
        if not isinstance(root_uri, str) or not root_uri:
            continue

        package_dir = package_root_from_uri(root_uri, package_config_path.parent)
        if package_dir is None:
            continue

        for gradle_path in (
            package_dir / "android/build.gradle",
            package_dir / "android/build.gradle.kts",
        ):
            if not gradle_path.is_file():
                continue

            text = gradle_path.read_text(encoding="utf-8")
            updated = re.sub(
                r"JavaVersion\.VERSION_(?:1_8|11)\b",
                "JavaVersion.VERSION_17",
                text,
            )
            updated = re.sub(
                r"(\bjvmTarget\s*=\s*)(['\"])(?:1\.8|11)\2",
                lambda match: f'{match.group(1)}{match.group(2)}17{match.group(2)}',
                updated,
            )

            if updated != text:
                write_if_changed(gradle_path, updated)
                changed_files += 1

    if changed_files == 0:
        print("Plugin JVM targets: no changes needed.")


def main() -> int:
    project_root = Path.cwd()

    if not (project_root / "pubspec.yaml").is_file():
        print(
            "Error: pubspec.yaml was not found. Run this script from the Flutter project root.",
            file=sys.stderr,
        )
        return 1

    print("Configuring MSQ-LiteNet Android project...")
    ensure_manifest(project_root)
    configure_app_gradle(project_root)
    ensure_gradle_property(project_root)
    align_plugin_gradle_targets(project_root)
    print("Android configuration completed.")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, RuntimeError) as error:
        print(f"Configuration failed: {error}", file=sys.stderr)
        raise SystemExit(1)
