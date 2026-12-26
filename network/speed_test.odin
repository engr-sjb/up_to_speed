#+vet unused unused-variables unused-imports shadowing using-stmt using-param style semicolon deprecated cast tabs  explicit-allocators
/*
    Copyright (c) 2026 Stephen Jersuit Benyah
    Licensed under the Proprietary Non-Commercial & No-Derivatives License with Anti-Training Clause (PONCND-AT) v1.0.
    See LICENSE and CONTRIBUTION_LICENSE_AGREEMENT.md in repository root.
    Prohibited: copying, reuse, redistribution, or use as training data for machine learning/AI.
*/

package network


import "core:c"
import "core:fmt"
import "core:mem"
import "core:net"
import "core:strings"
import "core:sync"
import "core:sys/posix"
import "core:thread"
import "core:time"

// CDN endpoints for speed testing
@(rodata)
SPEED_TEST_URLS := [3]string {
	"http://speedtest.tele2.net/1MB.zip",
	"http://proof.ovh.net/files/1Mb.dat",
	"http://ipv4.download.thinkbroadband.com/1MB.zip",
}

@(private)
SPEED_TEST_BYTES :: 1 * mem.Megabyte
@(private)
HISTORY_SAMPLES :: 60


Speed_Sample :: struct {
	timestamp: time.Time,
	mbps:      f64,
}

@(private)
Network_Interface_Stats_Flag, Network_Interface_Stats_Flags :: enum u8 {
		IS_REACHABLE,
		IS_TESTING,
	}, bit_set[Network_Interface_Stats_Flag;u8]
Network_Interface_stats :: struct {
	name:         string,
	current_mbps: f64,
	peak_mbps:    f64,
	avg_mbps:     f64,
	history:      [HISTORY_SAMPLES]Speed_Sample,
	history_head: int,
	sample_count: int,
	last_tested:  time.Time,
	flags:        Network_Interface_Stats_Flags,
}

Speed_Monitor :: struct {
	network_interfaces: map[string]^Network_Interface_stats,
	mu:                 sync.Mutex,
	running:            bool,
	interval_sec:       int,
}

monitor_init :: proc(allocator: mem.Allocator, m: ^Speed_Monitor, interval_sec: int = 5) {
	m.network_interfaces = make(map[string]^Network_Interface_stats, allocator)
	m.interval_sec = interval_sec
	m.running = true
}

monitor_destroy :: proc(allocator: mem.Allocator, m: ^Speed_Monitor) {
	m.running = false
	sync.mutex_lock(&m.mu)
	for _, v in m.network_interfaces do free(v, allocator)
	delete(m.network_interfaces)
	sync.mutex_unlock(&m.mu)
}

monitor_add_interface :: proc(allocator: mem.Allocator, monitor: ^Speed_Monitor, name: string) {
	sync.mutex_lock(&monitor.mu)
	defer sync.mutex_unlock(&monitor.mu)
	if name not_in monitor.network_interfaces {
		new_interface := new(Network_Interface_stats, allocator)
		new_interface.name = strings.clone(name, allocator)

		monitor.network_interfaces[strings.clone(name, allocator)] = new_interface // ?: i think we don't need a clone as we will not return till app is dead.
	}
}

monitor_remove_interface :: proc(allocator: mem.Allocator, monitor: ^Speed_Monitor, name: string) {
	sync.mutex_lock(&monitor.mu)
	defer sync.mutex_unlock(&monitor.mu)
	if s, ok := monitor.network_interfaces[name]; ok {
		delete_key(&monitor.network_interfaces, name)
		free(s, allocator)
	}
}

monitor_run :: proc(monitor: ^Speed_Monitor) {
	for monitor.running {
		defer free_all(context.temp_allocator)

		network_interfaces_names := make([dynamic]string, context.temp_allocator)
		sync.mutex_lock(&monitor.mu)
		for network_interface_name in monitor.network_interfaces do append(&network_interfaces_names, network_interface_name)
		sync.mutex_unlock(&monitor.mu)

		wg: sync.Wait_Group
		for network_interface_name in network_interfaces_names {
			sync.wait_group_add(&wg, 1)
			ctx := new_test_context(context.temp_allocator, monitor, network_interface_name, &wg)

			// Todo: This a bad idea, we need a thread pool here as we are starting a new thread for each every network_interface_name to test its speed.
			thread.run_with_data(
				ctx,
				proc(data: rawptr) {
					ctx := cast(^Test_Context)data
					// Note: We are not deleting the ctx because its allocated with temp and since its thread waits via wg before it free_all its temp, we are safe to not have to delete orr free here.
					// defer free(ctx)
					mbps, is_measured_speed_ok := measure_speed(ctx.network_interface_name)
					sync.mutex_lock(ctx.mu)

					network_interface_stats, is_found :=
						ctx.monitor.network_interfaces[ctx.network_interface_name]
					if is_found {
						// network_interface_stats.flags = ok
						if is_measured_speed_ok do network_interface_stats.flags += {.IS_REACHABLE}
						if is_measured_speed_ok do record_sample(network_interface_stats, mbps)
						// network_interface_stats.testing = false
						network_interface_stats.flags -= {.IS_TESTING}
						network_interface_stats.last_tested = time.now()
					}
					sync.mutex_unlock(ctx.mu)
					sync.wait_group_done(ctx.wg)
				},
			)
		}

		sync.wait_group_wait(&wg)
		time.sleep(time.Duration(monitor.interval_sec) * time.Second)
	}
}

best_interface :: proc(m: ^Speed_Monitor, min_mbps: f64) -> (string, f64) {
	sync.mutex_lock(&m.mu)
	defer sync.mutex_unlock(&m.mu)
	best_name := ""
	best_speed := 0.0
	for name, stats in m.network_interfaces {
		if (.IS_REACHABLE in stats.flags) &&
		   (stats.current_mbps >= min_mbps && stats.current_mbps > best_speed) {
			best_speed = stats.current_mbps
			best_name = name
		}
	}
	return best_name, best_speed
}

get_speeds_snapshot :: proc(allocator: mem.Allocator, monitor: ^Speed_Monitor) -> map[string]f64 {
	sync.mutex_lock(&monitor.mu)
	defer sync.mutex_unlock(&monitor.mu)
	result := make(map[string]f64, allocator)
	for name, stats in monitor.network_interfaces {
		result[strings.clone(name, allocator)] = stats.current_mbps
	}
	return result
}

// --------------_________ internal __________---------------
@(private)
Test_Context :: struct {
	network_interface_name: string,
	monitor:                ^Speed_Monitor,
	mu:                     ^sync.Mutex,
	wg:                     ^sync.Wait_Group,
}

@(private)
new_test_context :: proc(
	allocator: mem.Allocator,
	monitor: ^Speed_Monitor,
	name: string,
	wg: ^sync.Wait_Group,
) -> ^Test_Context {
	ctx := new(Test_Context, allocator)
	ctx.monitor = monitor
	ctx.network_interface_name = name
	ctx.mu = &monitor.mu
	ctx.wg = wg
	return ctx
}

@(private)
measure_speed :: proc(network_interface_name: string) -> (mbps: f64, ok: bool) {
	for url in SPEED_TEST_URLS {
		mbps, ok = http_download_speed(url, network_interface_name)
		if ok do return
	}
	return 0, false
}

@(private)
http_download_speed :: proc(url, network_interface_name: string) -> (mbps: f64, ok: bool) {
	host, path := parse_url(url)
	if host == "" do return 0, false

	ep4, _, resolve_err := net.resolve(host)
	if resolve_err != nil do return 0, false

	sock, sock_err := net.dial_tcp(ep4)
	if sock_err != nil do return 0, false
	defer net.close(sock)

	bind_socket_to_interface(sock, network_interface_name)

	req := fmt.tprintf("GET %s HTTP/1.0\r\nHost: %s\r\nConnection: close\r\n\r\n", path, host)
	net.send(sock, transmute([]byte)req)

	buf := make([]byte, 32 * mem.Kilobyte, context.temp_allocator)
	total_bytes := 0
	header_done := false
	start := time.now()

	for {
		n, recv_err := net.recv(sock, buf)
		if n <= 0 || recv_err != nil do break
		if !header_done {
			s := string(buf[:n])
			if idx := strings.index(s, "\r\n\r\n"); idx >= 0 {
				header_done = true
				total_bytes += n - idx - 4
			}
		} else {
			total_bytes += n
		}
		if total_bytes >= SPEED_TEST_BYTES do break
	}

	elapsed := time.since(start)
	if elapsed <= 0 || total_bytes < 1024 do return 0, false

	secs := f64(elapsed) / f64(time.Second)
	mbps = f64(total_bytes) * 8.0 / secs / 1_000_000.0
	return mbps, true
}

@(private)
record_sample :: proc(s: ^Network_Interface_stats, mbps: f64) {
	s.history[s.history_head] = Speed_Sample{time.now(), mbps}
	s.history_head = (s.history_head + 1) % HISTORY_SAMPLES
	if s.sample_count < HISTORY_SAMPLES do s.sample_count += 1

	s.current_mbps = mbps
	if mbps > s.peak_mbps do s.peak_mbps = mbps

	sum := 0.0
	for i := 0; i < s.sample_count; i += 1 {
		idx := (s.history_head - 1 - i + HISTORY_SAMPLES) % HISTORY_SAMPLES
		sum += s.history[idx].mbps
	}
	s.avg_mbps = sum / f64(s.sample_count)
}

@(private)
parse_url :: proc(url: string) -> (host, path: string) {
	new_url := url
	if strings.has_prefix(new_url, "http://") do new_url = new_url[7:]
	if strings.has_prefix(new_url, "https://") do new_url = new_url[8:]
	if idx := strings.index(new_url, "/"); idx >= 0 {
		return new_url[:idx], new_url[idx:]
	}
	return new_url, "/"
}

@(private)
// Bind socket to a specific interface using IP_BOUND_IF (macOS) via posix setsockopt
bind_socket_to_interface :: proc(sock: net.TCP_Socket, network_interface_name: string) {
	when ODIN_OS == .Darwin {
		IP_BOUND_IF :: 25 // macOS-specific socket option
		cname := strings.clone_to_cstring(network_interface_name, context.temp_allocator)
		// defer delete(cname)
		idx := posix.if_nametoindex(cname)
		if idx > 0 {
			// idx_val := c.uint(idx)
			posix.setsockopt(
				posix.FD(sock),
				c.int(posix.IPPROTO_IP),
				posix.Sock_Option(IP_BOUND_IF),
				&idx,
				posix.socklen_t(size_of(idx)),
			)
		}
	}
}
