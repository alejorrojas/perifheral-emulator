#include "PeripheralManager.hpp"

#include <atomic>
#include <chrono>
#include <csignal>
#include <cstring>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <thread>

// Default UUIDs for testing
namespace defaults {
    // Generic service UUID
    constexpr const char* SERVICE_UUID = "12345678-1234-1234-1234-123456789ABC";
    
    // Read/Write characteristic
    constexpr const char* CHAR_RW_UUID = "12345678-1234-1234-1234-123456789AB1";
    
    // Notify characteristic
    constexpr const char* CHAR_NOTIFY_UUID = "12345678-1234-1234-1234-123456789AB2";
    
    // Default advertising name
    constexpr const char* DEVICE_NAME = "BLE-Emulator";
    
    // Default notify interval in milliseconds
    constexpr int NOTIFY_INTERVAL_MS = 1000;
}

// Global for signal handling
static std::atomic<bool> g_running{true};

void signalHandler(int signum) {
    std::cout << "\n[SIGNAL] Received signal " << signum << ", shutting down...\n";
    g_running = false;
}

std::string formatTimestamp() {
    auto now = std::chrono::system_clock::now();
    auto time = std::chrono::system_clock::to_time_t(now);
    auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(
        now.time_since_epoch()) % 1000;
    
    std::stringstream ss;
    ss << std::put_time(std::localtime(&time), "%H:%M:%S")
       << '.' << std::setfill('0') << std::setw(3) << ms.count();
    return ss.str();
}

std::string bytesToHex(const std::vector<uint8_t>& data) {
    std::stringstream ss;
    ss << std::hex << std::setfill('0');
    for (size_t i = 0; i < data.size() && i < 16; ++i) {
        if (i > 0) ss << ' ';
        ss << std::setw(2) << static_cast<int>(data[i]);
    }
    if (data.size() > 16) {
        ss << " ... (" << data.size() << " bytes total)";
    }
    return ss.str();
}

void printUsage(const char* progName) {
    std::cout << "BLE Peripheral Emulator\n"
              << "Usage: " << progName << " [options]\n\n"
              << "Options:\n"
              << "  -n, --name <name>     Device name (default: " << defaults::DEVICE_NAME << ")\n"
              << "  -i, --interval <ms>   Notify interval in ms (default: " << defaults::NOTIFY_INTERVAL_MS << ")\n"
              << "  -s, --service <uuid>  Service UUID (default: " << defaults::SERVICE_UUID << ")\n"
              << "  -h, --help            Show this help message\n\n"
              << "Default characteristics:\n"
              << "  Read/Write: " << defaults::CHAR_RW_UUID << "\n"
              << "  Notify:     " << defaults::CHAR_NOTIFY_UUID << "\n";
}

int main(int argc, char* argv[]) {
    // Parse arguments
    std::string deviceName = defaults::DEVICE_NAME;
    std::string serviceUUID = defaults::SERVICE_UUID;
    int notifyIntervalMs = defaults::NOTIFY_INTERVAL_MS;
    
    for (int i = 1; i < argc; ++i) {
        if (strcmp(argv[i], "-h") == 0 || strcmp(argv[i], "--help") == 0) {
            printUsage(argv[0]);
            return 0;
        }
        else if ((strcmp(argv[i], "-n") == 0 || strcmp(argv[i], "--name") == 0) && i + 1 < argc) {
            deviceName = argv[++i];
        }
        else if ((strcmp(argv[i], "-i") == 0 || strcmp(argv[i], "--interval") == 0) && i + 1 < argc) {
            notifyIntervalMs = std::stoi(argv[++i]);
        }
        else if ((strcmp(argv[i], "-s") == 0 || strcmp(argv[i], "--service") == 0) && i + 1 < argc) {
            serviceUUID = argv[++i];
        }
        else {
            std::cerr << "Unknown option: " << argv[i] << "\n";
            printUsage(argv[0]);
            return 1;
        }
    }
    
    // Setup signal handlers
    signal(SIGINT, signalHandler);
    signal(SIGTERM, signalHandler);
    
    std::cout << "╔════════════════════════════════════════════════════════════╗\n"
              << "║           BLE Peripheral Emulator (macOS)                  ║\n"
              << "╚════════════════════════════════════════════════════════════╝\n\n";
    
    std::cout << "Configuration:\n"
              << "  Device Name:     " << deviceName << "\n"
              << "  Service UUID:    " << serviceUUID << "\n"
              << "  Notify Interval: " << notifyIntervalMs << " ms\n"
              << "  Char (R/W):      " << defaults::CHAR_RW_UUID << "\n"
              << "  Char (Notify):   " << defaults::CHAR_NOTIFY_UUID << "\n\n";
    
    // Create peripheral manager
    ble::PeripheralManager manager;
    
    // Set log callback
    manager.setLogCallback([](const std::string& msg) {
        std::cout << "[" << formatTimestamp() << "] " << msg << "\n";
    });
    
    // Set write callback
    manager.setWriteCallback([](const std::string& charUUID, const std::vector<uint8_t>& data) {
        std::cout << "[" << formatTimestamp() << "] WRITE to " << charUUID.substr(0, 8) << "...: "
                  << bytesToHex(data) << "\n";
    });
    
    // Configure service with two characteristics
    ble::ServiceConfig service;
    service.uuid = serviceUUID;
    
    // Read/Write characteristic
    ble::CharacteristicConfig rwChar;
    rwChar.uuid = defaults::CHAR_RW_UUID;
    rwChar.readable = true;
    rwChar.writable = true;
    rwChar.notifiable = false;
    rwChar.initialValue = {'H', 'e', 'l', 'l', 'o'};
    service.characteristics.push_back(rwChar);
    
    // Notify characteristic
    ble::CharacteristicConfig notifyChar;
    notifyChar.uuid = defaults::CHAR_NOTIFY_UUID;
    notifyChar.readable = true;
    notifyChar.writable = false;
    notifyChar.notifiable = true;
    notifyChar.initialValue = {0x00, 0x00, 0x00, 0x00};
    service.characteristics.push_back(notifyChar);
    
    manager.addService(service);
    
    std::cout << "Waiting for Bluetooth to power on...\n";
    
    // Start notify thread
    uint32_t notifyCounter = 0;
    std::thread notifyThread([&]() {
        // Wait for Bluetooth
        while (g_running && !manager.isPoweredOn()) {
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
        }
        
        // Start advertising once powered on
        if (g_running) {
            manager.startAdvertising(deviceName);
        }
        
        // Send notifications periodically
        while (g_running) {
            std::this_thread::sleep_for(std::chrono::milliseconds(notifyIntervalMs));
            
            if (!g_running) break;
            
            // Update notify characteristic with incrementing counter
            notifyCounter++;
            std::vector<uint8_t> data = {
                static_cast<uint8_t>((notifyCounter >> 24) & 0xFF),
                static_cast<uint8_t>((notifyCounter >> 16) & 0xFF),
                static_cast<uint8_t>((notifyCounter >> 8) & 0xFF),
                static_cast<uint8_t>(notifyCounter & 0xFF)
            };
            
            manager.updateCharacteristicValue(defaults::CHAR_NOTIFY_UUID, data);
            
            // Log every 10 notifications
            if (notifyCounter % 10 == 0) {
                std::cout << "[" << formatTimestamp() << "] Notify counter: " << notifyCounter << "\n";
            }
        }
    });
    
    // Run main loop (blocks until stopLoop is called)
    std::thread loopThread([&]() {
        manager.runLoop();
    });
    
    // Wait for shutdown signal
    while (g_running) {
        std::this_thread::sleep_for(std::chrono::milliseconds(100));
    }
    
    std::cout << "\nShutting down...\n";
    
    // Cleanup
    manager.stopAdvertising();
    manager.stopLoop();
    
    if (notifyThread.joinable()) {
        notifyThread.join();
    }
    if (loopThread.joinable()) {
        loopThread.join();
    }
    
    std::cout << "Goodbye!\n";
    return 0;
}

