package main

import "core:fmt"
import "core:thread"
import "core:time"
import "network"
import "config"
import "platform"
import "ui"
import NS "core:sys/darwin/Foundation"
import AK "vendor:darwin/AppKit"

App :: struct {
    cfg:      config.Config,
    monitor:  network.Speed_Monitor,
    switcher: network.Switcher,
    menu_bar: ui.Menu_Bar,
    window:   ui.Window,
}

g_app: ^App

main :: proc() {
    app: App
    g_app = &app

    cfg, ok := config.load()
    app.cfg = ok ? cfg : config.default_config()

    ifaces := platform.list_interfaces()
    defer delete(ifaces)

    network.monitor_init(&app.monitor, app.cfg.test_interval_sec)
    for iface in ifaces {
        if iface.active {
            network.monitor_add_interface(&app.monitor, iface.name)
        }
    }

    network.switcher_init(&app.switcher, &app.monitor, &app.cfg,
        proc(from, to: string, speed: f64) {
            fmt.printf("[switch] %s → %s @ %.1f Mbps\n", from, to, speed)
            g_app.menu_bar.switch_item->setTitle(
                ui.ns(fmt.tprintf("Switched: %s → %s (%.1f Mbps)", from, to, speed)))
        })

    network.apply_app_rules(&app.switcher)

    thread.run_with_data(&app, proc(data: rawptr) {
        network.monitor_run(&(cast(^App)data).monitor)
    })
    thread.run_with_data(&app, proc(data: rawptr) {
        network.switcher_run(&(cast(^App)data).switcher)
    })

    // UI refresh thread - updates menu bar and window every second
    thread.run_with_data(&app, proc(data: rawptr) {
        a := cast(^App)data
        for {
            time.sleep(time.Second)
            speeds := network.get_speeds_snapshot(&a.monitor)
            best, best_speed := network.best_interface(&a.monitor, a.cfg.min_speed_mbps)
            ui.menu_bar_update(&a.menu_bar, best, best_speed, speeds)
            ui.window_refresh(&a.window)
            delete(speeds)
        }
    })

    // macOS: run NSApplication on main thread
    NSApp := AK.Application_sharedApplication()
    NSApp->setActivationPolicy(.Accessory) // menu bar only, no dock icon
    NSApp->activateIgnoringOtherApps(true)

    ui.menu_bar_init(&app.menu_bar)
    ui.window_create(&app.window, &app.monitor, &app.cfg)

    NSApp->run()
}
