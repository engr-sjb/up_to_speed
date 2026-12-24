package platform

// Platform abstraction layer.
// To add Windows/Linux: implement these procedures in platform/windows.odin or platform/linux.odin
// with the appropriate //+build tag.

Network_Interface :: struct {
    name:         string,
    display_name: string,
    kind:         Interface_Kind,
    active:       bool,
    ip:           string,
}

Interface_Kind :: enum {
    WiFi,
    Ethernet,
    USB_Tethering,
    VPN,
    Other,
}

Route_Rule :: struct {
    pid:            int,
    interface_name: string,
    app_path:       string,
}
