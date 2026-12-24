# Up to Speed

Multi-interface network manager for macOS. Monitors all active network interfaces, picks the fastest, and switches automatically. Supports per-app routing rules.

## Features

- Real-time speed monitoring per interface (Wi-Fi, Ethernet, USB tethering, VPN)
- Auto-switches to fastest interface above a configurable minimum speed
- Per-app routing: assign specific apps (or browser tabs via proxy) to specific interfaces
- Menu bar live speed display + full dashboard window
- Persistent settings in `~/.config/up_to_speed/config.json`
- Hysteresis + cooldown to prevent flapping

## Build

```bash
# Requires Odin compiler: https://odin-lang.org
./build.sh          # debug build
./build.sh release  # optimized build
```

Produces `UpToSpeed.app` bundle.

## Architecture

```
up_to_speed/
├── main.odin               # Entry point, wires all components
├── platform/
│   ├── platform.odin       # Abstraction interface (add Windows/Linux here)
│   └── macos.odin          # macOS: route, scutil, pf, ifconfig
├── network/
│   ├── speed_test.odin     # Concurrent per-interface speed measurement
│   └── switcher.odin       # Auto-switch logic with hysteresis
├── config/
│   └── settings.odin       # JSON config persistence
└── ui/
    ├── menu_bar.odin        # NSStatusBar menu bar (macOS)
    └── window.odin          # Main dashboard window (macOS)
```

## Adding Windows / Linux

1. Create `platform/windows.odin` with `//+build windows` tag
2. Implement the same 5 procedures from `platform/platform.odin`:
   - `list_interfaces` → use `GetAdaptersInfo` / `ip link`
   - `set_default_route` → use `route add` / `ip route`
   - `apply_app_route` → Windows: WFP callout driver; Linux: `ip rule` + cgroups/iptables
   - `remove_app_route`
   - `get_interface_kind`
3. Create `ui/windows.odin` / `ui/linux.odin` for platform-specific UI
   - Windows: Win32 tray icon + WinForms/Direct2D
   - Linux: GTK4 or Qt via bindings

## Per-App Routing

macOS uses `pf` firewall anchors + `IP_BOUND_IF` socket option.

Config example (`~/.config/up_to_speed/config.json`):
```json
{
  "min_speed_mbps": 5.0,
  "auto_switch": true,
  "test_interval_sec": 5,
  "app_rules": [
    { "app_path": "/Applications/Safari.app",  "interface_name": "en0" },
    { "app_path": "/Applications/Slack.app",   "interface_name": "en1" }
  ]
}
```

## Permissions Required

- Root (or `sudo`) for `route`, `pfctl` commands
- Network access for speed tests
- Accessibility (optional, for per-browser-tab routing via AppleScript)

## Browser Tab Routing

Per-tab routing is not directly possible at the OS level. The approach used:
1. Run a local SOCKS5 proxy per interface (one proxy bound to each interface IP)
2. Use a browser extension (provided separately) that routes tabs to the correct proxy based on rules you set in the app
