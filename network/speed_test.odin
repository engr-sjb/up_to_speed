package network

import "core:net"
import "core:time"
import "core:sync"
import "core:thread"
import "core:fmt"
import "core:strings"
import "core:c"
import posix "core:sys/posix"

// CDN endpoints for speed testing
SPEED_TEST_URLS :: []string{
    "http://speedtest.tele2.net/1MB.zip",
    "http://proof.ovh.net/files/1Mb.dat",
    "http://ipv4.download.thinkbroadband.com/1MB.zip",
}

SPEED_TEST_BYTES :: 1 * 1024 * 1024
HISTORY_SAMPLES  :: 60

Speed_Sample :: struct {
    timestamp: time.Time,
    mbps:      f64,
}

Interface_Speed :: struct {
    name:         string,
    current_mbps: f64,
    peak_mbps:    f64,
    avg_mbps:     f64,
    history:      [HISTORY_SAMPLES]Speed_Sample,
    history_head: int,
    sample_count: int,
    last_tested:  time.Time,
    testing:      bool,
    reachable:    bool,
}

Speed_Monitor :: struct {
    interfaces:   map[string]^Interface_Speed,
    mu:           sync.Mutex,
    running:      bool,
    interval_sec: int,
}

monitor_init :: proc(m: ^Speed_Monitor, interval_sec: int = 5) {
    m.interfaces   = make(map[string]^Interface_Speed)
    m.interval_sec = interval_sec
    m.running      = true
}

monitor_destroy :: proc(m: ^Speed_Monitor) {
    m.running = false
    sync.mutex_lock(&m.mu)
    for _, v in m.interfaces do free(v)
    delete(m.interfaces)
    sync.mutex_unlock(&m.mu)
}

monitor_add_interface :: proc(m: ^Speed_Monitor, name: string) {
    sync.mutex_lock(&m.mu)
    defer sync.mutex_unlock(&m.mu)
    if name not_in m.interfaces {
        s := new(Interface_Speed)
        s.name = strings.clone(name)
        m.interfaces[strings.clone(name)] = s
    }
}

monitor_remove_interface :: proc(m: ^Speed_Monitor, name: string) {
    sync.mutex_lock(&m.mu)
    defer sync.mutex_unlock(&m.mu)
    if s, ok := m.interfaces[name]; ok {
        delete_key(&m.interfaces, name)
        free(s)
    }
}

monitor_run :: proc(m: ^Speed_Monitor) {
    for m.running {
        names := make([dynamic]string, context.temp_allocator)
        sync.mutex_lock(&m.mu)
        for k in m.interfaces do append(&names, k)
        sync.mutex_unlock(&m.mu)

        wg: sync.Wait_Group
        for name in names {
            sync.wait_group_add(&wg, 1)
            ctx := new_test_context(m, name, &wg)
            thread.run_with_data(ctx, proc(data: rawptr) {
                ctx := cast(^Test_Context)data
                defer free(ctx)
                mbps, ok := measure_speed(ctx.iface_name)
                sync.mutex_lock(ctx.mu)
                if s, found := ctx.m.interfaces[ctx.iface_name]; found {
                    s.reachable = ok
                    if ok do record_sample(s, mbps)
                    s.testing    = false
                    s.last_tested = time.now()
                }
                sync.mutex_unlock(ctx.mu)
                sync.wait_group_done(ctx.wg)
            })
        }
        sync.wait_group_wait(&wg)
        time.sleep(time.Duration(m.interval_sec) * time.Second)
    }
}

best_interface :: proc(m: ^Speed_Monitor, min_mbps: f64) -> (string, f64) {
    sync.mutex_lock(&m.mu)
    defer sync.mutex_unlock(&m.mu)
    best_name  := ""
    best_speed := 0.0
    for name, s in m.interfaces {
        if s.reachable && s.current_mbps >= min_mbps && s.current_mbps > best_speed {
            best_speed = s.current_mbps
            best_name  = name
        }
    }
    return best_name, best_speed
}

get_speeds_snapshot :: proc(m: ^Speed_Monitor) -> map[string]f64 {
    sync.mutex_lock(&m.mu)
    defer sync.mutex_unlock(&m.mu)
    result := make(map[string]f64)
    for name, s in m.interfaces {
        result[strings.clone(name)] = s.current_mbps
    }
    return result
}

// ── internal ──────────────────────────────────────────────────────────────────

Test_Context :: struct {
    m:          ^Speed_Monitor,
    iface_name: string,
    mu:         ^sync.Mutex,
    wg:         ^sync.Wait_Group,
}

new_test_context :: proc(m: ^Speed_Monitor, name: string, wg: ^sync.Wait_Group) -> ^Test_Context {
    ctx := new(Test_Context)
    ctx.m          = m
    ctx.iface_name = name
    ctx.mu         = &m.mu
    ctx.wg         = wg
    return ctx
}

measure_speed :: proc(iface_name: string) -> (mbps: f64, ok: bool) {
    for url in SPEED_TEST_URLS {
        mbps, ok = http_download_speed(url, iface_name)
        if ok do return
    }
    return 0, false
}

http_download_speed :: proc(url, iface_name: string) -> (mbps: f64, ok: bool) {
    host, path := parse_url(url)
    if host == "" do return 0, false

    ep4, _, resolve_err := net.resolve(host)
    if resolve_err != nil do return 0, false

    sock, sock_err := net.dial_tcp(ep4)
    if sock_err != nil do return 0, false
    defer net.close(sock)

    bind_socket_to_interface(sock, iface_name)

    req := fmt.tprintf("GET %s HTTP/1.0\r\nHost: %s\r\nConnection: close\r\n\r\n", path, host)
    net.send(sock, transmute([]byte)req)

    buf := make([]byte, 32 * 1024, context.temp_allocator)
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
    mbps  = f64(total_bytes) * 8.0 / secs / 1_000_000.0
    return mbps, true
}

record_sample :: proc(s: ^Interface_Speed, mbps: f64) {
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

parse_url :: proc(url: string) -> (host, path: string) {
    s := url
    if strings.has_prefix(s, "http://")  do s = s[7:]
    if strings.has_prefix(s, "https://") do s = s[8:]
    if idx := strings.index(s, "/"); idx >= 0 {
        return s[:idx], s[idx:]
    }
    return s, "/"
}

// Bind socket to a specific interface using IP_BOUND_IF (macOS) via posix setsockopt
bind_socket_to_interface :: proc(sock: net.TCP_Socket, iface_name: string) {
    when ODIN_OS == .Darwin {
        IP_BOUND_IF :: 25 // macOS-specific socket option
        cname := strings.clone_to_cstring(iface_name)
        defer delete(cname)
        idx := posix.if_nametoindex(cname)
        if idx > 0 {
            idx_val := c.uint(idx)
            posix.setsockopt(
                posix.FD(sock),
                c.int(posix.IPPROTO_IP),
                posix.Sock_Option(IP_BOUND_IF),
                &idx_val,
                posix.socklen_t(size_of(idx_val)),
            )
        }
    }
}
