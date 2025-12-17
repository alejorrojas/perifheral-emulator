#import <CoreBluetooth/CoreBluetooth.h>
#import <Foundation/Foundation.h>

#include "PeripheralManager.hpp"
#include <atomic>
#include <map>
#include <mutex>

// Forward declare the Impl class for the delegate
namespace ble {
class PeripheralManagerImpl;
}

// Objective-C delegate class (declared early for Impl reference)
@interface BLEPeripheralDelegate : NSObject <CBPeripheralManagerDelegate>
@property (nonatomic, assign) ble::PeripheralManagerImpl* impl;
@end

namespace ble {

// Helper to convert std::string to NSString
static NSString* toNSString(const std::string& str) {
    return [NSString stringWithUTF8String:str.c_str()];
}

// Helper to convert NSString to std::string
static std::string fromNSString(NSString* str) {
    return str ? std::string([str UTF8String]) : std::string();
}

// Helper to convert std::vector<uint8_t> to NSData
static NSData* toNSData(const std::vector<uint8_t>& data) {
    return [NSData dataWithBytes:data.data() length:data.size()];
}

// Helper to convert NSData to std::vector<uint8_t>
static std::vector<uint8_t> fromNSData(NSData* data) {
    if (!data) return {};
    const uint8_t* bytes = static_cast<const uint8_t*>([data bytes]);
    return std::vector<uint8_t>(bytes, bytes + [data length]);
}

} // namespace ble

namespace ble {

// Implementation class - public so ObjC delegate can access it
class PeripheralManagerImpl {
public:
    CBPeripheralManager* peripheralManager = nil;
    BLEPeripheralDelegate* delegate = nil;
    
    LogCallback logCallback;
    WriteCallback writeCallback;
    
    std::map<std::string, CBMutableCharacteristic*> characteristics;
    std::map<std::string, std::vector<uint8_t>> characteristicValues;
    std::map<std::string, NSMutableSet*> subscribedCentrals;
    
    NSMutableArray<CBMutableService*>* pendingServices = [[NSMutableArray alloc] init];
    std::string advertisingName;
    
    std::atomic<bool> poweredOn{false};
    std::atomic<bool> running{false};
    std::atomic<bool> advertising{false};
    
    mutable std::mutex dataMutex;
    
    void log(const std::string& message) {
        if (logCallback) {
            logCallback(message);
        }
    }
    
    void handleWrite(const std::string& charUUID, const std::vector<uint8_t>& data) {
        {
            std::lock_guard<std::mutex> lock(dataMutex);
            characteristicValues[charUUID] = data;
        }
        if (writeCallback) {
            writeCallback(charUUID, data);
        }
    }
    
    void notifySubscribers(const std::string& charUUID) {
        auto it = characteristics.find(charUUID);
        if (it == characteristics.end()) return;
        
        CBMutableCharacteristic* characteristic = it->second;
        std::vector<uint8_t> value;
        {
            std::lock_guard<std::mutex> lock(dataMutex);
            auto valIt = characteristicValues.find(charUUID);
            if (valIt != characteristicValues.end()) {
                value = valIt->second;
            }
        }
        
        NSData* data = toNSData(value);
        BOOL success = [peripheralManager updateValue:data
                                    forCharacteristic:characteristic
                                 onSubscribedCentrals:nil];
        if (!success) {
            log("Warning: Failed to send notification for " + charUUID + " (queue full)");
        }
    }
};

} // namespace ble

@implementation BLEPeripheralDelegate

- (void)peripheralManagerDidUpdateState:(CBPeripheralManager *)peripheral {
    switch (peripheral.state) {
        case CBManagerStatePoweredOn:
            _impl->poweredOn = true;
            _impl->log("Bluetooth state: PoweredOn");
            
            // Add pending services
            for (CBMutableService* service in _impl->pendingServices) {
                [peripheral addService:service];
            }
            [_impl->pendingServices removeAllObjects];
            break;
        case CBManagerStatePoweredOff:
            _impl->poweredOn = false;
            _impl->log("Bluetooth state: PoweredOff");
            break;
        case CBManagerStateUnauthorized:
            _impl->poweredOn = false;
            _impl->log("Bluetooth state: Unauthorized - check System Preferences > Privacy & Security > Bluetooth");
            break;
        case CBManagerStateUnsupported:
            _impl->poweredOn = false;
            _impl->log("Bluetooth state: Unsupported on this device");
            break;
        case CBManagerStateResetting:
            _impl->poweredOn = false;
            _impl->log("Bluetooth state: Resetting");
            break;
        case CBManagerStateUnknown:
        default:
            _impl->poweredOn = false;
            _impl->log("Bluetooth state: Unknown");
            break;
    }
}

- (void)peripheralManager:(CBPeripheralManager *)peripheral
            didAddService:(CBService *)service
                    error:(NSError *)error {
    if (error) {
        _impl->log("Error adding service " + ble::fromNSString([service.UUID UUIDString]) + 
                   ": " + ble::fromNSString([error localizedDescription]));
    } else {
        _impl->log("Service added: " + ble::fromNSString([service.UUID UUIDString]));
        
        // Start advertising if requested
        if (_impl->advertising && !peripheral.isAdvertising) {
            NSMutableArray* serviceUUIDs = [NSMutableArray array];
            for (auto& pair : _impl->characteristics) {
                // We'll advertise the service UUID from the first characteristic
                CBMutableCharacteristic* ch = pair.second;
                if (ch.service) {
                    [serviceUUIDs addObject:ch.service.UUID];
                    break;
                }
            }
            
            NSDictionary* advertisementData = @{
                CBAdvertisementDataLocalNameKey: ble::toNSString(_impl->advertisingName),
                CBAdvertisementDataServiceUUIDsKey: serviceUUIDs
            };
            [peripheral startAdvertising:advertisementData];
        }
    }
}

- (void)peripheralManagerDidStartAdvertising:(CBPeripheralManager *)peripheral
                                       error:(NSError *)error {
    if (error) {
        _impl->log("Error starting advertising: " + ble::fromNSString([error localizedDescription]));
    } else {
        _impl->log("Advertising started with name: " + _impl->advertisingName);
    }
}

- (void)peripheralManager:(CBPeripheralManager *)peripheral
                  central:(CBCentral *)central
didSubscribeToCharacteristic:(CBCharacteristic *)characteristic {
    std::string uuid = ble::fromNSString([characteristic.UUID UUIDString]);
    _impl->log("Central subscribed to characteristic: " + uuid);
    
    auto it = _impl->subscribedCentrals.find(uuid);
    if (it == _impl->subscribedCentrals.end()) {
        _impl->subscribedCentrals[uuid] = [NSMutableSet set];
    }
    [_impl->subscribedCentrals[uuid] addObject:central];
}

- (void)peripheralManager:(CBPeripheralManager *)peripheral
                  central:(CBCentral *)central
didUnsubscribeFromCharacteristic:(CBCharacteristic *)characteristic {
    std::string uuid = ble::fromNSString([characteristic.UUID UUIDString]);
    _impl->log("Central unsubscribed from characteristic: " + uuid);
    
    auto it = _impl->subscribedCentrals.find(uuid);
    if (it != _impl->subscribedCentrals.end()) {
        [it->second removeObject:central];
    }
}

- (void)peripheralManager:(CBPeripheralManager *)peripheral
    didReceiveReadRequest:(CBATTRequest *)request {
    std::string uuid = ble::fromNSString([request.characteristic.UUID UUIDString]);
    _impl->log("Read request for characteristic: " + uuid);
    
    std::vector<uint8_t> value;
    {
        std::lock_guard<std::mutex> lock(_impl->dataMutex);
        auto it = _impl->characteristicValues.find(uuid);
        if (it != _impl->characteristicValues.end()) {
            value = it->second;
        }
    }
    
    if (request.offset > value.size()) {
        [peripheral respondToRequest:request withResult:CBATTErrorInvalidOffset];
        return;
    }
    
    NSData* data = ble::toNSData(std::vector<uint8_t>(value.begin() + request.offset, value.end()));
    request.value = data;
    [peripheral respondToRequest:request withResult:CBATTErrorSuccess];
    
    _impl->log("Responded to read with " + std::to_string(value.size()) + " bytes");
}

- (void)peripheralManager:(CBPeripheralManager *)peripheral
  didReceiveWriteRequests:(NSArray<CBATTRequest *> *)requests {
    for (CBATTRequest* request in requests) {
        std::string uuid = ble::fromNSString([request.characteristic.UUID UUIDString]);
        std::vector<uint8_t> data = ble::fromNSData(request.value);
        
        _impl->log("Write request for characteristic: " + uuid + " (" + std::to_string(data.size()) + " bytes)");
        _impl->handleWrite(uuid, data);
        
        [peripheral respondToRequest:request withResult:CBATTErrorSuccess];
    }
}

- (void)peripheralManagerIsReadyToUpdateSubscribers:(CBPeripheralManager *)peripheral {
    _impl->log("Ready to update subscribers (queue cleared)");
}

@end

namespace ble {

PeripheralManager::PeripheralManager() : impl_(std::make_unique<PeripheralManagerImpl>()) {
    impl_->delegate = [[BLEPeripheralDelegate alloc] init];
    impl_->delegate.impl = impl_.get();
    
    dispatch_queue_t queue = dispatch_queue_create("com.ble.peripheral", DISPATCH_QUEUE_SERIAL);
    impl_->peripheralManager = [[CBPeripheralManager alloc] initWithDelegate:impl_->delegate
                                                                       queue:queue];
}

PeripheralManager::~PeripheralManager() {
    stopLoop();
    stopAdvertising();
    impl_->peripheralManager = nil;
    impl_->delegate = nil;
}

void PeripheralManager::setLogCallback(LogCallback callback) {
    impl_->logCallback = std::move(callback);
}

void PeripheralManager::setWriteCallback(WriteCallback callback) {
    impl_->writeCallback = std::move(callback);
}

void PeripheralManager::addService(const ServiceConfig& config) {
    CBUUID* serviceUUID = [CBUUID UUIDWithString:toNSString(config.uuid)];
    CBMutableService* service = [[CBMutableService alloc] initWithType:serviceUUID primary:YES];
    
    NSMutableArray* chars = [NSMutableArray array];
    
    for (const auto& charConfig : config.characteristics) {
        CBCharacteristicProperties props = 0;
        CBAttributePermissions perms = 0;
        
        if (charConfig.readable) {
            props |= CBCharacteristicPropertyRead;
            perms |= CBAttributePermissionsReadable;
        }
        if (charConfig.writable) {
            props |= CBCharacteristicPropertyWrite;
            props |= CBCharacteristicPropertyWriteWithoutResponse;
            perms |= CBAttributePermissionsWriteable;
        }
        if (charConfig.notifiable) {
            props |= CBCharacteristicPropertyNotify;
        }
        
        CBUUID* charUUID = [CBUUID UUIDWithString:toNSString(charConfig.uuid)];
        
        CBMutableCharacteristic* characteristic = [[CBMutableCharacteristic alloc]
            initWithType:charUUID
              properties:props
                   value:nil  // Dynamic value
             permissions:perms];
        
        [chars addObject:characteristic];
        
        // Store characteristic reference
        impl_->characteristics[charConfig.uuid] = characteristic;
        impl_->characteristicValues[charConfig.uuid] = charConfig.initialValue;
        impl_->subscribedCentrals[charConfig.uuid] = [NSMutableSet set];
        
        impl_->log("Configured characteristic: " + charConfig.uuid + 
                   " (read=" + std::to_string(charConfig.readable) +
                   ", write=" + std::to_string(charConfig.writable) +
                   ", notify=" + std::to_string(charConfig.notifiable) + ")");
    }
    
    service.characteristics = chars;
    
    if (impl_->poweredOn) {
        [impl_->peripheralManager addService:service];
    } else {
        [impl_->pendingServices addObject:service];
        impl_->log("Service " + config.uuid + " queued (waiting for Bluetooth to power on)");
    }
}

void PeripheralManager::startAdvertising(const std::string& localName) {
    impl_->advertisingName = localName;
    impl_->advertising = true;
    
    if (impl_->poweredOn && !impl_->peripheralManager.isAdvertising) {
        NSMutableArray* serviceUUIDs = [NSMutableArray array];
        for (auto& pair : impl_->characteristics) {
            CBMutableCharacteristic* ch = pair.second;
            if (ch.service) {
                [serviceUUIDs addObject:ch.service.UUID];
                break;
            }
        }
        
        NSDictionary* advertisementData = @{
            CBAdvertisementDataLocalNameKey: toNSString(localName),
            CBAdvertisementDataServiceUUIDsKey: serviceUUIDs
        };
        [impl_->peripheralManager startAdvertising:advertisementData];
    } else {
        impl_->log("Advertising will start when Bluetooth is ready and services are added");
    }
}

void PeripheralManager::stopAdvertising() {
    impl_->advertising = false;
    if (impl_->peripheralManager.isAdvertising) {
        [impl_->peripheralManager stopAdvertising];
        impl_->log("Advertising stopped");
    }
}

void PeripheralManager::updateCharacteristicValue(const std::string& charUUID, const std::vector<uint8_t>& data) {
    {
        std::lock_guard<std::mutex> lock(impl_->dataMutex);
        impl_->characteristicValues[charUUID] = data;
    }
    impl_->notifySubscribers(charUUID);
}

std::vector<uint8_t> PeripheralManager::getCharacteristicValue(const std::string& charUUID) const {
    std::lock_guard<std::mutex> lock(impl_->dataMutex);
    auto it = impl_->characteristicValues.find(charUUID);
    if (it != impl_->characteristicValues.end()) {
        return it->second;
    }
    return {};
}

bool PeripheralManager::isPoweredOn() const {
    return impl_->poweredOn;
}

void PeripheralManager::runLoop() {
    impl_->running = true;
    impl_->log("Starting main run loop...");
    
    while (impl_->running) {
        @autoreleasepool {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                     beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        }
    }
    
    impl_->log("Run loop stopped");
}

void PeripheralManager::stopLoop() {
    impl_->running = false;
}

} // namespace ble

