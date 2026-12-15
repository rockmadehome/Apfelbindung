#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$ROOT/.build"

swiftc -D APFELBINDUNG_LOGIC_TESTS -o "$ROOT/.build/logic-tests" \
  "$ROOT/Apfelbindung/Core/DirectConnectTracker.swift" \
  "$ROOT/Apfelbindung/Core/ReconnectPolicy.swift" \
  "$ROOT/Apfelbindung/Core/KeepAliveProfile.swift" \
  "$ROOT/Apfelbindung/Core/ConnectionPacket.swift" \
  "$ROOT/Apfelbindung/Core/PluginManifest.swift" \
  "$ROOT/Apfelbindung/Core/PluginCompatibility.swift" \
  "$ROOT/Apfelbindung/Core/PairingPolicy.swift" \
  "$ROOT/Apfelbindung/Core/PayloadTransfer.swift" \
  "$ROOT/Apfelbindung/Core/ContactsService.swift" \
  "$ROOT/Apfelbindung/Core/SMSStore.swift" \
  "$ROOT/Apfelbindung/Core/SystemState.swift" \
  "$ROOT/Apfelbindung/Core/LockScreenController.swift" \
  "$ROOT/Apfelbindung/Core/RunCommandStore.swift" \
  "$ROOT/Apfelbindung/Core/MediaRemoteController.swift" \
  "$ROOT/Apfelbindung/Core/CoreAudioController.swift" \
  "$ROOT/Apfelbindung/Plugins/ConnectivityReportPlugin.swift" \
  "$ROOT/Apfelbindung/Plugins/RunCommandPlugin.swift" \
  "$ROOT/Apfelbindung/Plugins/MediaControlPlugin.swift" \
  "$ROOT/Apfelbindung/Plugins/MediaRemotePlugin.swift" \
  "$ROOT/Apfelbindung/Plugins/SystemVolumePlugin.swift" \
  "$ROOT/Apfelbindung/Plugins/RemoteSystemVolumePlugin.swift" \
  "$ROOT/Apfelbindung/Plugins/TelephonyPlugin.swift" \
  "$ROOT/Apfelbindung/Core/AccessibilityPermission.swift" \
  "$ROOT/Apfelbindung/Core/InputEventController.swift" \
  "$ROOT/Apfelbindung/Core/InputCaptureController.swift" \
  "$ROOT/Apfelbindung/Plugins/MousepadPlugin.swift" \
  "$ROOT/Apfelbindung/Plugins/RemoteKeyboardPlugin.swift" \
  "$ROOT/Apfelbindung/Plugins/PresenterPlugin.swift" \
  "$ROOT/Apfelbindung/Plugins/DigitizerPlugin.swift" \
  "$ROOT/Apfelbindung/Plugins/InputSharingPlugin.swift" \
  "$ROOT/Apfelbindung/Core/SFTPService.swift" \
  "$ROOT/Apfelbindung/Core/OutgoingNotificationService.swift" \
  "$ROOT/Apfelbindung/Plugins/SFTPPlugin.swift" \
  "$ROOT/Apfelbindung/Plugins/SendNotificationsPlugin.swift" \
  "$ROOT/Apfelbindung/Core/Logger.swift" \
  "$ROOT/Apfelbindung/Core/UpdateChecker.swift" \
  "$ROOT/Apfelbindung/Core/LocalizationSupport.swift" \
  "$ROOT/Tools/LogicTests/main.swift"

"$ROOT/.build/logic-tests"
