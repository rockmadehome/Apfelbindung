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
  "$ROOT/Apfelbindung/Core/PairingPolicy.swift" \
  "$ROOT/Apfelbindung/Core/PayloadTransfer.swift" \
  "$ROOT/Apfelbindung/Core/ContactsService.swift" \
  "$ROOT/Apfelbindung/Core/SMSStore.swift" \
  "$ROOT/Apfelbindung/Core/SystemState.swift" \
  "$ROOT/Apfelbindung/Core/LockScreenController.swift" \
  "$ROOT/Apfelbindung/Core/RunCommandStore.swift" \
  "$ROOT/Apfelbindung/Plugins/ConnectivityReportPlugin.swift" \
  "$ROOT/Apfelbindung/Plugins/RunCommandPlugin.swift" \
  "$ROOT/Tools/LogicTests/main.swift"

"$ROOT/.build/logic-tests"
