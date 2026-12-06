#!/usr/bin/env bash
set -e
flutter create --platforms=android --org com.msqlitenet --project-name msq_litenet_app .
flutter pub get
python3 scripts/configure_android.py
flutter build apk --release
echo "APK Ready: build/app/outputs/flutter-apk/app-release.apk"
