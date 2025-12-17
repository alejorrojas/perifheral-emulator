# BLE Peripheral Emulator

A macOS command-line tool that emulates a Bluetooth Low Energy (BLE) peripheral device using CoreBluetooth. Useful for testing BLE central implementations (like SimpleBLE) when you don't have physical BLE hardware available.

## Features

- Advertises as a BLE peripheral with configurable device name
- Exposes a service with two characteristics:
  - **Read/Write characteristic**: Stores data written by centrals, readable anytime
  - **Notify characteristic**: Sends periodic notifications with an incrementing counter
- Configurable notification interval
- Detailed logging of all BLE events

## Requirements

- macOS 10.15+ (Catalina or later)
- CMake 3.20+
- Xcode Command Line Tools (for clang/clang++)
- Bluetooth hardware and permissions

## Build

```bash
# Configure
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release

# Build
cmake --build build
```

## Run

```bash
# Run with defaults
./build/ble-peripheral

# Run with custom name and interval
./build/ble-peripheral --name "MyDevice" --interval 500
```

### Command Line Options

| Option | Description | Default |
|--------|-------------|---------|
| `-n, --name <name>` | BLE device advertising name | `BLE-Emulator` |
| `-i, --interval <ms>` | Notification interval in milliseconds | `1000` |
| `-s, --service <uuid>` | Service UUID | `12345678-1234-1234-1234-123456789ABC` |
| `-h, --help` | Show help message | - |

## Default UUIDs

| Type | UUID |
|------|------|
| Service | `12345678-1234-1234-1234-123456789ABC` |
| Read/Write Characteristic | `12345678-1234-1234-1234-123456789AB1` |
| Notify Characteristic | `12345678-1234-1234-1234-123456789AB2` |

## Usage with SimpleBLE

Once the emulator is running, you can connect to it using SimpleBLE:

```cpp
#include <simpleble/SimpleBLE.h>

// Scan for peripherals
auto adapter = SimpleBLE::Adapter::get_adapters()[0];
adapter.scan_for(5000);

for (auto& peripheral : adapter.scan_get_results()) {
    if (peripheral.identifier() == "BLE-Emulator") {
        peripheral.connect();
        
        // Read from R/W characteristic
        auto data = peripheral.read("12345678-1234-1234-1234-123456789ABC",
                                    "12345678-1234-1234-1234-123456789AB1");
        
        // Subscribe to notifications
        peripheral.notify("12345678-1234-1234-1234-123456789ABC",
                         "12345678-1234-1234-1234-123456789AB2",
                         [](SimpleBLE::ByteArray data) {
                             // Handle notification
                         });
        
        // Write to R/W characteristic
        peripheral.write_request("12345678-1234-1234-1234-123456789ABC",
                                "12345678-1234-1234-1234-123456789AB1",
                                "Hello from central!");
    }
}
```

## Bluetooth Permissions

On first run, macOS will prompt for Bluetooth permissions. Make sure to allow access in **System Preferences > Privacy & Security > Bluetooth**.

If you see "Unauthorized" state, the app needs Bluetooth permission. For terminal apps, you may need to grant permission to Terminal.app or your terminal emulator.

## Troubleshooting

### "Bluetooth state: Unauthorized"
Grant Bluetooth permission to your terminal app in System Preferences.

### "Bluetooth state: PoweredOff"
Turn on Bluetooth in the menu bar or System Preferences.

### "Bluetooth state: Unsupported"
Your Mac doesn't have compatible Bluetooth hardware, or you're running in a VM without BLE passthrough.

### Notifications not being received
Make sure the central has subscribed to the notify characteristic. The emulator logs subscription events.

## License

MIT

