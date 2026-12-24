//+build darwin
package ui

import "core:fmt"
import "core:strings"
import "core:mem"
import NS  "core:sys/darwin/Foundation"
import OC  "core:sys/darwin/ObjectiveC"
import AK  "vendor:darwin/AppKit"

// GCD: dispatch UI work to the main thread from background threads
foreign import libdispatch "system:System"
foreign libdispatch {
    dispatch_get_main_queue :: proc "c" () -> rawptr ---
    dispatch_async_f        :: proc "c" (queue: rawptr, ctx: rawptr, work: proc "c" (ctx: rawptr)) ---
}

Menu_Bar :: struct {
    status_item:  ^AK.StatusItem,
    menu:         ^AK.Menu,
    speed_item:   ^AK.MenuItem,
    iface_item:   ^AK.MenuItem,
    switch_item:  ^AK.MenuItem,
}

menu_bar_init :: proc(mb: ^Menu_Bar) {
    status_bar    := AK.StatusBar_systemStatusBar()
    mb.status_item = status_bar->statusItemWithLength(AK.VariableStatusItemLength)
    mb.status_item->setTitle(ns("⚡ --"))

    mb.menu       = AK.Menu.alloc()->initWithTitle(ns(""))
    mb.speed_item  = make_item("Speed: measuring...", nil, "")
    mb.iface_item  = make_item("Interfaces: --", nil, "")
    mb.switch_item = make_item("", nil, "")

    sep1      := AK.MenuItem_separatorItem()
    open_item := make_item("Open Up to Speed...", nil, "u")
    sep2      := AK.MenuItem_separatorItem()
    quit_item := make_item("Quit", OC.sel_registerName("terminate:"), "q")

    items := []^AK.MenuItem{
        mb.speed_item, mb.iface_item, mb.switch_item,
        sep1, open_item, sep2, quit_item,
    }
    for item in items do mb.menu->addItem(item)
    mb.status_item->setMenu(mb.menu)
}

// Safe to call from any thread — dispatches to main thread
menu_bar_update :: proc(mb: ^Menu_Bar, iface_name: string, speed_mbps: f64, all_speeds: map[string]f64) {
    Ctx :: struct {
        mb:         ^Menu_Bar,
        title:      string,
        speed_line: string,
        iface_line: string,
    }
    ctx := new(Ctx)
    ctx.mb         = mb
    ctx.title      = fmt.aprintf("⚡ %.1f Mbps", speed_mbps)
    ctx.speed_line = fmt.aprintf("Active: %s @ %.1f Mbps", iface_name, speed_mbps)

    sb := strings.builder_make()
    for name, spd in all_speeds do fmt.sbprintf(&sb, "%s: %.1f  ", name, spd)
    ctx.iface_line = strings.to_string(sb)

    dispatch_async_f(dispatch_get_main_queue(), ctx, proc "c" (raw: rawptr) {
        ctx := cast(^Ctx)raw
        ctx.mb.status_item->setTitle(ns_c(ctx.title))
        ctx.mb.speed_item->setTitle(ns_c(ctx.speed_line))
        ctx.mb.iface_item->setTitle(ns_c(ctx.iface_line))
        delete(ctx.title)
        delete(ctx.speed_line)
        delete(ctx.iface_line)
        free(ctx)
    })
}

menu_bar_notify_switch :: proc(mb: ^Menu_Bar, from, to: string, speed: f64) {
    Ctx :: struct { mb: ^Menu_Bar, text: string }
    ctx := new(Ctx)
    ctx.mb   = mb
    ctx.text = fmt.aprintf("Switched: %s → %s (%.1f Mbps)", from, to, speed)
    dispatch_async_f(dispatch_get_main_queue(), ctx, proc "c" (raw: rawptr) {
        ctx := cast(^Ctx)raw
        ctx.mb.switch_item->setTitle(ns_c(ctx.text))
        delete(ctx.text)
        free(ctx)
    })
}

// ── helpers ───────────────────────────────────────────────────────────────────

make_item :: proc(title: string, action: OC.SEL, key: string) -> ^AK.MenuItem {
    return AK.MenuItem.alloc()->initWithTitle(ns(title), action, ns(key))
}

// Temp-allocator NSString (safe on main thread only)
ns :: proc(s: string) -> ^NS.String {
    cstr := strings.clone_to_cstring(s, context.temp_allocator)
    return NS.String_stringWithUTF8String(cstr)
}

// Heap-allocated NSString (safe to pass across threads via dispatch)
ns_c :: proc(s: string) -> ^NS.String {
    cstr := strings.clone_to_cstring(s)
    defer delete(cstr)
    return NS.String_stringWithUTF8String(cstr)
}
