//+build darwin

#+vet unused unused-variables unused-imports shadowing using-stmt using-param style deprecated cast explicit-allocators
/*
    Copyright (c) 2026 Stephen Jersuit Benyah
    Licensed under the Proprietary Non-Commercial & No-Derivatives License with Anti-Training Clause (PONCND-AT) v1.0.
    See LICENSE and CONTRIBUTION_LICENSE_AGREEMENT.md in repository root.
    Prohibited: copying, reuse, redistribution, or use as training data for machine learning/AI.
*/


package platform

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"

NETWORK_SETUP :: "networksetup"
// networksetup -getairportnetwork en0
NETWORK_SETUP_GET_AIRPORT_ARG :: "-getairportnetwork" // and en0 to get the actual name of the wifi.
NETWORK_SETUP_GET_ALL_HARDWARE_PORTS :: "-listallhardwareports"

/* 
        Todo: List
    - find a way t reload interfaces if devices are plugged in after app has started and be. able to pick it. mid activities. 
*/

list_interfaces :: proc(allocator: mem.Allocator) -> []Network_Interface {
	list_hardware_ports_str, _, err := run_cmd(
		context.temp_allocator,
		{NETWORK_SETUP, NETWORK_SETUP_GET_ALL_HARDWARE_PORTS},
	)
	if err != 0 do return nil

	// Todo: Get the devices actual connection name and use that as name rather than device name.


	network_interfaces := make([dynamic]Network_Interface, allocator)
	lines := strings.split_lines(list_hardware_ports_str, context.temp_allocator)
	// defer delete(lines, allocator)

	index := 0
	for index < len(lines) {
		// for index in 0 ..< len(lines) {
		line := strings.trim_space(lines[index])
		if strings.has_prefix(line, "Hardware Port: ") {
			display := strings.trim_space(strings.trim_prefix(line, "Hardware Port: "))
			device_name_line :=
				lines[index + 1] if index + 1 < len(lines) else "Unknown Device Name"
			device_name := strings.trim_space(
				strings.trim_prefix(strings.trim_space(device_name_line), "Device: "),
			)

			network_interface := Network_Interface {
				name         = strings.clone(device_name, allocator),
				display_name = strings.clone(display, allocator),
				ip           = get_interface_ip(allocator, device_name),
				kind         = get_interface_kind(device_name),
				active       = is_interface_active(device_name),
			}
			append(&network_interfaces, network_interface)
			index += 3
			continue
		}
		index += 1
	}

	return network_interfaces[:]
}

delete_list_interfaces :: proc(allocator: mem.Allocator, network_interfaces: []Network_Interface) {
	for ni, _ in network_interfaces {
		delete(ni.name, allocator)
		delete(ni.display_name, allocator)
		delete(ni.ip, allocator)

	}

	delete(network_interfaces, allocator)
}

rescan_network_interfaces :: proc() {

}

set_default_route :: proc(network_interface: string) -> bool {
	gateway := get_gateway(context.temp_allocator, network_interface)
	if gateway == "" do return false

	run_cmd(context.temp_allocator, {"route", "-n", "delete", "default"})
	_, _, err := run_cmd(
		context.temp_allocator,
		{"route", "-n", "add", "default", gateway, "-ifscope", network_interface},
	)
	if err != 0 do return false

	svc := get_service_for_interface(context.temp_allocator, network_interface)
	if svc != "" {
		script := fmt.tprintf(
			"open\nget State:/Network/Service/%s/DNS\nset State:/Network/Global/DNS\nquit\n",
			svc,
		)
		run_cmd_stdin(context.temp_allocator, {"scutil"}, script)
	}
	return true
}

apply_app_route :: proc(rule: Route_Rule) -> bool {
	anchor := fmt.tprintf(
		"pass out route-to (%s %s) from any to any tag APP_ROUTE_%d\n",
		rule.interface_name,
		get_gateway(context.temp_allocator, rule.interface_name),
		rule.pid,
	)
	anchor_file := fmt.tprintf("/etc/pf.anchors/up_to_speed_%d", rule.pid)
	_ = os.write_entire_file(anchor_file, transmute([]byte)anchor)
	run_cmd(
		context.temp_allocator,
		{"pfctl", "-a", fmt.tprintf("up_to_speed/%d", rule.pid), "-f", anchor_file},
	)
	return true
}

remove_app_route :: proc(app_path: string) -> bool {
	return true
}

get_interface_kind :: proc(name: string) -> Interface_Kind {
	if strings.has_prefix(name, "en") {
		info, _, _ := run_cmd(context.temp_allocator, {"networksetup", "-getinfo", name})
		if strings.contains(info, "Wi-Fi") do return .WIFI
		return .ETHERNET
	}
	if strings.has_prefix(name, "utun") || strings.has_prefix(name, "ipsec") do return .VPN
	return .OTHER
}

// ########################### helpers ####################

@(private)
is_interface_active :: proc(name: string) -> bool {
	out, _, err := run_cmd(context.temp_allocator, {"ifconfig", name})
	if err != 0 do return false
	return strings.contains(out, "status: active") || strings.contains(out, "inet ")
}


@(private)
get_interface_ip :: proc(allocator: mem.Allocator, name: string) -> string {
	out, _, _ := run_cmd(context.temp_allocator, {"ipconfig", "getifaddr", name})
	return strings.clone(strings.trim_space(out), allocator)
}

@(private)
get_gateway :: proc(allocator: mem.Allocator, network_interface: string) -> string {
	out, _, err := run_cmd(
		context.temp_allocator,
		{"route", "-n", "get", "default", "-ifscope", network_interface},
	)
	if err != 0 do return ""
	for line in strings.split_lines(out, context.temp_allocator) {
		l := strings.trim_space(line)
		if strings.has_prefix(l, "gateway:") {
			return strings.clone(strings.trim_space(strings.trim_prefix(l, "gateway:")), allocator)
		}
	}
	return ""
}

@(private)
get_service_for_interface :: proc(allocator: mem.Allocator, network_interface: string) -> string {
	out, _, _ := run_cmd(context.temp_allocator, {"scutil", "--nwi"})
	lines := strings.split_lines(out, context.temp_allocator)

	for i_index := 0; i_index < len(lines); i_index += 1 {
		if strings.contains(lines[i_index], network_interface) {
			for j_index := i_index; j_index >= 0 && j_index > i_index - 5; j_index -= 1 {
				line := strings.trim_space(lines[j_index])
				if len(line) == 36 && line[8] == '-' do return strings.clone(line, allocator)
			}
		}
	}
	return ""
}

@(private)
run_cmd :: proc(allocator: mem.Allocator, args: []string) -> (string, string, int) {
	desc := os.Process_Desc {
		command = args,
	}
	// notice:the stdout_bytes and  stderr need to be freed.
	state, stdout_bytes, stderr_bytes, err := os.process_exec(desc, allocator)
	if err != nil do return "", "", 1

	return transmute(string)stdout_bytes, transmute(string)stderr_bytes, state.exit_code
}

@(private)
run_cmd_stdin :: proc(
	allocator: mem.Allocator,
	args: []string,
	stdin_data: string,
) -> (
	string,
	int,
) {
	tmp := "/tmp/up_to_speed_stdin"
	_ = os.write_entire_file(tmp, transmute([]byte)stdin_data)
	defer os.remove(tmp)

	f, ferr := os.open(tmp)
	if ferr != nil do return "", 1
	defer os.close(f)

	desc := os.Process_Desc {
		command = args,
		stdin   = f,
	}
	state, stdout_bytes, _, err := os.process_exec(desc, allocator)
	if err != nil do return "", 1
	return string(stdout_bytes), state.exit_code
}
