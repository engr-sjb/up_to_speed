package config

import "core:os"
import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:path/filepath"

CONFIG_DIR  :: "~/.config/up_to_speed"
CONFIG_FILE :: "~/.config/up_to_speed/config.json"

App_Rule :: struct {
    app_path:       string `json:"app_path"`,
    app_name:       string `json:"app_name"`,
    interface_name: string `json:"interface_name"`,
}

Config :: struct {
    min_speed_mbps:    f64        `json:"min_speed_mbps"`,
    auto_switch:       bool       `json:"auto_switch"`,
    test_interval_sec: int        `json:"test_interval_sec"`,
    preferred_order:   []string   `json:"preferred_order"`,
    app_rules:         []App_Rule `json:"app_rules"`,
    show_in_menu_bar:  bool       `json:"show_in_menu_bar"`,
    notify_on_switch:  bool       `json:"notify_on_switch"`,
    launch_at_login:   bool       `json:"launch_at_login"`,
}

default_config :: proc() -> Config {
    return Config{
        min_speed_mbps    = 1.0,
        auto_switch       = true,
        test_interval_sec = 5,
        show_in_menu_bar  = true,
        notify_on_switch  = true,
    }
}

load :: proc() -> (Config, bool) {
    path := expand_path(CONFIG_FILE)
    data, err := os.read_entire_file_from_path(path, context.allocator)
    if err != nil do return default_config(), false
    defer delete(data)

    cfg: Config
    jerr := json.unmarshal(data, &cfg)
    if jerr != nil do return default_config(), false
    return cfg, true
}

save :: proc(cfg: ^Config) -> bool {
    dir := expand_path(CONFIG_DIR)
    _ = os.make_directory(dir)

    data, err := json.marshal(cfg^, {pretty = true})
    if err != nil do return false
    defer delete(data)

    path := expand_path(CONFIG_FILE)
    return os.write_entire_file(path, data) == nil
}

add_app_rule :: proc(cfg: ^Config, rule: App_Rule) {
    for &r in cfg.app_rules {
        if r.app_path == rule.app_path {
            r = rule
            return
        }
    }
    rules := make([dynamic]App_Rule)
    append(&rules, ..cfg.app_rules)
    append(&rules, rule)
    delete(cfg.app_rules)
    cfg.app_rules = rules[:]
}

remove_app_rule :: proc(cfg: ^Config, app_path: string) {
    new_rules := make([dynamic]App_Rule)
    for r in cfg.app_rules {
        if r.app_path != app_path do append(&new_rules, r)
    }
    delete(cfg.app_rules)
    cfg.app_rules = new_rules[:]
}

expand_path :: proc(path: string) -> string {
    if strings.has_prefix(path, "~/") {
        home := os.get_env_alloc("HOME", context.allocator)
        joined, _ := filepath.join({home, path[2:]})
        return joined
    }
    return path
}
