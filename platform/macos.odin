//+build darwin
package platform

import "core:os"
import "core:strings"
import "core:fmt"

list_interfaces :: proc() -> []Network_Interface {
    out, err := run_cmd({"networksetup", "-listallhardwareports"})
    if err != 0 do return nil

    ifaces := make([dynamic]Network_Interface)
    lines := strings.split_lines(out)
    defer delete(lines)

    i := 0
    for i < len(lines) {
        line := strings.trim_space(lines[i])
        if strings.has_prefix(line, "Hardware Port:") {
            display := strings.trim_space(strings.trim_prefix(line, "Hardware Port:"))
            dev_line := lines[i+1] if i + 1 < len(lines) else ""
            name := strings.trim_space(strings.trim_prefix(strings.trim_space(dev_line), "Device:"))

            iface := Network_Interface{
                name         = strings.clone(name),
                display_name = strings.clone(display),
                kind         = get_interface_kind(name),
                active       = is_interface_active(name),
                ip           = get_interface_ip(name),
            }
            append(&ifaces, iface)
            i += 3
            continue
        }
        i += 1
    }
    return ifaces[:]
}

set_default_route :: proc(iface: string) -> bool {
    gw := get_gateway(iface)
    if gw == "" do return false

    run_cmd({"route", "-n", "delete", "default"})
    _, err := run_cmd({"route", "-n", "add", "default", gw, "-ifscope", iface})
    if err != 0 do return false

    svc := get_service_for_interface(iface)
    if svc != "" {
        script := fmt.tprintf(
            "open\nget State:/Network/Service/%s/DNS\nset State:/Network/Global/DNS\nquit\n", svc)
        run_cmd_stdin({"scutil"}, script)
    }
    return true
}

apply_app_route :: proc(rule: Route_Rule) -> bool {
    anchor := fmt.tprintf(
        "pass out route-to (%s %s) from any to any tag APP_ROUTE_%d\n",
        rule.interface_name,
        get_gateway(rule.interface_name),
        rule.pid,
    )
    anchor_file := fmt.tprintf("/etc/pf.anchors/up_to_speed_%d", rule.pid)
    _ = os.write_entire_file(anchor_file, transmute([]byte)anchor)
    run_cmd({"pfctl", "-a", fmt.tprintf("up_to_speed/%d", rule.pid), "-f", anchor_file})
    return true
}

remove_app_route :: proc(app_path: string) -> bool {
    return true
}

get_interface_kind :: proc(name: string) -> Interface_Kind {
    if strings.has_prefix(name, "en") {
        info, _ := run_cmd({"networksetup", "-getinfo", name})
        if strings.contains(info, "Wi-Fi") do return .WiFi
        return .Ethernet
    }
    if strings.has_prefix(name, "utun") || strings.has_prefix(name, "ipsec") do return .VPN
    return .Other
}

// ── helpers ───────────────────────────────────────────────────────────────────

is_interface_active :: proc(name: string) -> bool {
    out, err := run_cmd({"ifconfig", name})
    if err != 0 do return false
    return strings.contains(out, "status: active") || strings.contains(out, "inet ")
}

get_interface_ip :: proc(name: string) -> string {
    out, _ := run_cmd({"ipconfig", "getifaddr", name})
    return strings.clone(strings.trim_space(out))
}

get_gateway :: proc(iface: string) -> string {
    out, err := run_cmd({"route", "-n", "get", "default", "-ifscope", iface})
    if err != 0 do return ""
    for line in strings.split_lines(out) {
        l := strings.trim_space(line)
        if strings.has_prefix(l, "gateway:") {
            return strings.clone(strings.trim_space(strings.trim_prefix(l, "gateway:")))
        }
    }
    return ""
}

get_service_for_interface :: proc(iface: string) -> string {
    out, _ := run_cmd({"scutil", "--nwi"})
    lines := strings.split_lines(out)
    for i := 0; i < len(lines); i += 1 {
        if strings.contains(lines[i], iface) {
            for j := i; j >= 0 && j > i-5; j -= 1 {
                l := strings.trim_space(lines[j])
                if len(l) == 36 && l[8] == '-' do return strings.clone(l)
            }
        }
    }
    return ""
}

run_cmd :: proc(args: []string) -> (string, int) {
    desc := os.Process_Desc{command = args}
    state, stdout_bytes, _, err := os.process_exec(desc, context.allocator)
    if err != nil do return "", 1
    return string(stdout_bytes), state.exit_code
}

run_cmd_stdin :: proc(args: []string, stdin_data: string) -> (string, int) {
    tmp := "/tmp/up_to_speed_stdin"
    _ = os.write_entire_file(tmp, transmute([]byte)stdin_data)
    defer os.remove(tmp)

    f, ferr := os.open(tmp)
    if ferr != nil do return "", 1
    defer os.close(f)

    desc := os.Process_Desc{
        command = args,
        stdin   = f,
    }
    state, stdout_bytes, _, err := os.process_exec(desc, context.allocator)
    if err != nil do return "", 1
    return string(stdout_bytes), state.exit_code
}
