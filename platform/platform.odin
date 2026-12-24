package platform

// Platform abstraction layer.
// To add Windows/Linux: implement these procedures in platform/windows.odin or platform/linux.odin
// with the appropriate "//+build tag".

Network_Interface :: struct {
	name:         string,
	display_name: string,
	ip:           string,
	kind:         Interface_Kind,
	active:       bool,
}

Interface_Kind :: enum u8 {
	WIFI          = 0,
	ETHERNET      = 1,
	USB_TETHERING = 2,
	VPN           = 3,
	OTHER         = 4,
}

Route_Rule :: struct {
	interface_name: string,
	app_path:       string,
	pid:            int,
}
