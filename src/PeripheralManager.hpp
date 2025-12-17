#pragma once

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace ble {

// Forward declaration for pimpl
class PeripheralManagerImpl;

/// Configuration for a BLE characteristic
struct CharacteristicConfig {
    std::string uuid;
    bool readable = true;
    bool writable = false;
    bool notifiable = false;
    std::vector<uint8_t> initialValue;
};

/// Configuration for a BLE service
struct ServiceConfig {
    std::string uuid;
    std::vector<CharacteristicConfig> characteristics;
};

/// Callback types
using LogCallback = std::function<void(const std::string&)>;
using WriteCallback = std::function<void(const std::string& charUUID, const std::vector<uint8_t>& data)>;

/// PeripheralManager - wraps CBPeripheralManager for BLE peripheral emulation
class PeripheralManager {
public:
    PeripheralManager();
    ~PeripheralManager();

    // Non-copyable
    PeripheralManager(const PeripheralManager&) = delete;
    PeripheralManager& operator=(const PeripheralManager&) = delete;

    /// Set logging callback
    void setLogCallback(LogCallback callback);

    /// Set write callback (called when central writes to a characteristic)
    void setWriteCallback(WriteCallback callback);

    /// Add a service with characteristics
    void addService(const ServiceConfig& config);

    /// Start advertising with the given local name
    void startAdvertising(const std::string& localName);

    /// Stop advertising
    void stopAdvertising();

    /// Update the value of a characteristic (triggers notify if subscribed)
    void updateCharacteristicValue(const std::string& charUUID, const std::vector<uint8_t>& data);

    /// Get current value of a characteristic
    std::vector<uint8_t> getCharacteristicValue(const std::string& charUUID) const;

    /// Check if Bluetooth is powered on
    bool isPoweredOn() const;

    /// Run the main loop (blocks, processes events)
    void runLoop();

    /// Stop the run loop
    void stopLoop();

private:
    std::unique_ptr<PeripheralManagerImpl> impl_;
};

} // namespace ble

