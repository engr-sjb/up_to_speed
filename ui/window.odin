//+build darwin
package ui

import "core:fmt"
import "core:strings"
import NS  "core:sys/darwin/Foundation"
import CG  "core:sys/darwin/CoreGraphics"
import AK  "vendor:darwin/AppKit"
import "../network"
import "../config"

Window :: struct {
    window:       ^AK.Window,
    speed_labels: map[string]^AK.TextField,
    active_label: ^AK.TextField,
    monitor:      ^network.Speed_Monitor,
    cfg:          ^config.Config,
}

window_create :: proc(w: ^Window, monitor: ^network.Speed_Monitor, cfg: ^config.Config) {
    w.monitor      = monitor
    w.cfg          = cfg
    w.speed_labels = make(map[string]^AK.TextField)

    style := AK.WindowStyleMask{.Titled, .Closable, .Miniaturizable, .Resizable}
    rect  := NS.Rect{origin = {0, 0}, size = {600, 400}}

    win := AK.Window.alloc()->initWithContentRect_styleMask_backing_defer(
        rect, style, .Buffered, false)
    win->setTitle(ns("Up to Speed"))
    w.window = win

    content := win->contentView()

    w.active_label = AK.TextField_labelWithString(ns("Active: detecting..."))
    w.active_label->setFrame(NS.Rect{origin = {16, 360}, size = {568, 24}})
    set_font(w.active_label, 14, false)
    content->addSubview(w.active_label)

    min_lbl := AK.TextField_labelWithString(
        ns(fmt.tprintf("Min speed: %.0f Mbps  |  Auto-switch: %v",
            cfg.min_speed_mbps, cfg.auto_switch)))
    min_lbl->setFrame(NS.Rect{origin = {16, 16}, size = {568, 20}})
    set_font(min_lbl, 11, false)
    content->addSubview(min_lbl)

    win->makeKeyAndOrderFront(nil)
}

// Safe to call from any thread
window_refresh :: proc(w: ^Window) {
    speeds := network.get_speeds_snapshot(w.monitor)
    best, best_speed := network.best_interface(w.monitor, w.cfg.min_speed_mbps)

    Ctx :: struct {
        w:          ^Window,
        speeds:     map[string]f64,
        active_str: string,
    }
    ctx := new(Ctx)
    ctx.w          = w
    ctx.speeds     = speeds
    ctx.active_str = fmt.aprintf("Active: %s @ %.1f Mbps", best, best_speed)

    dispatch_async_f(dispatch_get_main_queue(), ctx, proc "c" (raw: rawptr) {
        ctx := cast(^Ctx)raw
        ctx.w.active_label->setStringValue(ns_c(ctx.active_str))

        y : CG.Float = 330
        for name, spd in ctx.speeds {
            label_str := fmt.tprintf("%s: %.1f Mbps", name, spd)
            if lbl, ok := ctx.w.speed_labels[name]; ok {
                lbl->setStringValue(ns_c(label_str))
            } else {
                lbl = AK.TextField_labelWithString(ns_c(label_str))
                lbl->setFrame(NS.Rect{origin = {16, y}, size = {568, 20}})
                set_font(lbl, 13, false)
                ctx.w.window->contentView()->addSubview(lbl)
                ctx.w.speed_labels[name] = lbl
                y -= 26
            }
        }
        delete(ctx.speeds)
        delete(ctx.active_str)
        free(ctx)
    })
}

// ── helpers ───────────────────────────────────────────────────────────────────

set_font :: proc(ctrl: ^AK.TextField, size: CG.Float, bold: bool) {
    font := AK.Font_boldSystemFontOfSize(size) if bold else AK.Font_systemFontOfSize_(size)
    ctrl->setFont(font)
}
