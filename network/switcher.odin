package network

import "core:sync"
import "core:thread"
import "core:time"
import "core:fmt"
import "../platform"
import "../config"

SWITCH_HYSTERESIS_MBPS :: 5.0  // must be this much faster to trigger a switch
SWITCH_COOLDOWN        :: 10   // seconds between switches to avoid flapping

Switcher :: struct {
    monitor:          ^Speed_Monitor,
    cfg:              ^config.Config,
    current_iface:    string,
    last_switch_time: time.Time,
    mu:               sync.Mutex,
    running:          bool,
    on_switch:        proc(from, to: string, speed: f64), // UI callback
}

switcher_init :: proc(s: ^Switcher, monitor: ^Speed_Monitor, cfg: ^config.Config, cb: proc(from, to: string, speed: f64)) {
    s.monitor   = monitor
    s.cfg       = cfg
    s.running   = true
    s.on_switch = cb
}

switcher_run :: proc(s: ^Switcher) {
    for s.running {
        time.sleep(2 * time.Second)
        switcher_tick(s)
    }
}

switcher_tick :: proc(s: ^Switcher) {
    sync.mutex_lock(&s.mu)
    defer sync.mutex_unlock(&s.mu)

    // Respect cooldown to prevent flapping
    if time.since(s.last_switch_time) < time.Duration(SWITCH_COOLDOWN) * time.Second do return

    best, best_speed := best_interface(s.monitor, s.cfg.min_speed_mbps)
    if best == "" || best == s.current_iface do return

    // Only switch if new interface is meaningfully faster
    current_speed := 0.0
    if s.current_iface != "" {
        speeds := get_speeds_snapshot(s.monitor)
        current_speed = speeds[s.current_iface]
        delete(speeds)
    }

    if best_speed < current_speed + SWITCH_HYSTERESIS_MBPS do return

    // Apply the switch
    if platform.set_default_route(best) {
        from := s.current_iface
        s.current_iface    = best
        s.last_switch_time = time.now()
        if s.on_switch != nil do s.on_switch(from, best, best_speed)
    }
}

// Apply per-app routing rules from config
apply_app_rules :: proc(s: ^Switcher) {
    for rule in s.cfg.app_rules {
        pr := platform.Route_Rule{
            app_path       = rule.app_path,
            interface_name = rule.interface_name,
        }
        platform.apply_app_route(pr)
    }
}

switcher_stop :: proc(s: ^Switcher) {
    s.running = false
}
