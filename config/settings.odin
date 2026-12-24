#+vet  unused-variables  shadowing using-stmt using-param style semicolon deprecated cast tabs explicit-allocators
/*
	Copyright (c) 2026 Stephen Jersuit Benyah
	Licensed under the Proprietary Non-Commercial & No-Derivatives License with Anti-Training Clause (PONCND-AT) v1.0.
	See LICENSE and CONTRIBUTION_LICENSE_AGREEMENT.md in repository root.
	Prohibited: copying, reuse, redistribution, or use as training data for machine learning/AI.
*/

package config

import "core:encoding/json"
import "core:flags"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"

CONFIG_DIR :: "~/.config/up_to_speed"
CONFIG_FILE :: "~/.config/up_to_speed/config.json"

// App_Rule describes ...
App_Rule :: struct {
	app_path:       string `json:"app_path"`,
	app_name:       string `json:"app_name"`,
	interface_name: string `json:"interface_name"`,
}
@(private)
Config_Flag, Config_Flags :: enum u8 {
		AUTO_SWITCH_INTERFACE      = 0,
		SHOW_IN_MENU_BAR           = 1,
		ON_SWITCH_INTERFACE_NOTIFY = 2,
		ON_LOGIN_LAUNCH            = 3,
	}, bit_set[Config_Flag;u8]

Config :: struct {
	min_speed_mbps:    f64 `json:"min_speed_mbps"`,
	test_interval_sec: int `json:"test_interval_sec"`,
	preferred_order:   []string `json:"preferred_order"`,
	app_rules:         []App_Rule `json:"app_rules"`,
	flags:             Config_Flags `json:"flags"`,

	// Todo: Put this into an enum flag since the user sets these through the app and not directly into a json file.
	// auto_switch:       bool `json:"auto_switch"`,
	// show_in_menu_bar:  bool `json:"show_in_menu_bar"`,
	// notify_on_switch:  bool `json:"notify_on_switch"`,
	// launch_at_login:   bool `json:"launch_at_login"`,
}

default_config :: proc() -> Config {
	return Config {
		min_speed_mbps    = 1.0,
		test_interval_sec = 5,
		flags             = {
			.AUTO_SWITCH_INTERFACE,
			.SHOW_IN_MENU_BAR,
			.ON_SWITCH_INTERFACE_NOTIFY,
			.ON_LOGIN_LAUNCH,
		},
		// auto_switch = true,
		// show_in_menu_bar = true,
		// notify_on_switch = true,
	}
}

load_saved_or_default :: proc() -> (config: Config, is_saved_config: bool) {
	path := expand_path(context.temp_allocator, CONFIG_FILE)
	data, err := os.read_entire_file_from_path(path, context.allocator)
	if err != nil do return default_config(), false
	defer delete(data, context.allocator)

	cfg: Config
	err_json := json.unmarshal(data, &cfg, allocator = context.allocator) // notice: We do an allocation here. We need to know when we can delete it.
	if err_json != nil do return default_config(), false
	return cfg, true
}

save :: proc(cfg: ^Config) -> bool {
	dir := expand_path(context.temp_allocator, CONFIG_DIR)
	_ = os.make_directory(dir)

	data, err := json.marshal(cfg^, {pretty = true}, allocator = context.allocator)
	if err != nil do return false
	defer delete(data, context.allocator)

	path := expand_path(context.temp_allocator, CONFIG_FILE)
	return os.write_entire_file(path, data) == nil
}

add_app_rule :: proc(cfg: ^Config, rule: App_Rule) {
	for &r in cfg.app_rules {
		if r.app_path == rule.app_path {
			r = rule
			return
		}
	}

	rules := make([dynamic]App_Rule, context.allocator)
	append(&rules, ..cfg.app_rules)
	append(&rules, rule)

	// Note: Delete previous allocation
	delete(cfg.app_rules, context.allocator)

	cfg.app_rules = rules[:]
}

remove_app_rule :: proc(allocator: mem.Allocator, cfg: ^Config, app_path: string) {
	new_rules := make([dynamic]App_Rule, allocator)
	for r in cfg.app_rules {
		if r.app_path != app_path do append(&new_rules, r)
	}
	delete(cfg.app_rules, allocator)
	cfg.app_rules = new_rules[:]
}

expand_path :: proc(allocator: mem.Allocator, path: string) -> string {
	if strings.has_prefix(path, "~/") {
		// Todo: We might get an empty string, handle it. Also we might need a term allocator?
		home := os.get_env_alloc("HOME", allocator)
		joined, _ := filepath.join({home, path[2:]}, allocator)
		return joined
	}
	return path
}
