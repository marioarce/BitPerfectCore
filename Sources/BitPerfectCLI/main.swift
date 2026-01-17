import Foundation
import BitPerfectCore

@main
struct BitPerfectCLI {
    static func main() async {
        let arguments = CommandLine.arguments
        
        guard arguments.count > 1 else {
            printUsage()
            return
        }
        
        let command = arguments[1]
        
        do {
            switch command {
            case "devices", "list":
                try await listDevices()
            case "info":
                guard arguments.count > 2 else {
                    print("Error: Device name or ID required")
                    print("Usage: BitPerfectCLI info <device-name-or-id>")
                    return
                }
                try await deviceInfo(arguments[2])
            case "test-samplerate", "test-sr":
                guard arguments.count > 2 else {
                    print("Error: Sample rate required")
                    print("Usage: BitPerfectCLI test-samplerate <rate>")
                    return
                }
                guard let sampleRate = Double(arguments[2]) else {
                    print("Error: Invalid sample rate")
                    return
                }
                try await testSampleRate(sampleRate)
            case "default":
                try await showDefaultDevice()
            case "help", "--help", "-h":
                printUsage()
            case "version", "--version", "-v":
                printVersion()
            default:
                print("Error: Unknown command '\(command)'")
                printUsage()
            }
        } catch {
            print("Error: \(error.localizedDescription)")
            exit(1)
        }
    }
    
    static func printUsage() {
        print("""
        BitPerfectCLI - Test utility for BitPerfectCore
        
        Usage:
            BitPerfectCLI <command> [options]
        
        Commands:
            devices, list              List all audio devices
            info <device>              Show detailed device information
            test-samplerate <rate>     Test sample rate configuration
            default                    Show default output device
            help                       Show this help message
            version                    Show version information
        
        Examples:
            BitPerfectCLI devices
            BitPerfectCLI info "Built-in Output"
            BitPerfectCLI test-samplerate 96000
            BitPerfectCLI default
        """)
    }
    
    static func printVersion() {
        print("BitPerfectCLI v0.1.0")
        print("BitPerfectCore - Phase 1: Core Audio Foundation")
        print("Part of the Perfecta ecosystem")
    }
    
    static func listDevices() async throws {
        print("🎵 Enumerating Audio Devices...\n")
        
        let manager = AudioDeviceManager()
        let devices = try manager.enumerateDevices()
        
        guard !devices.isEmpty else {
            print("No audio devices found.")
            return
        }
        
        print("Found \(devices.count) device(s):\n")
        
        for (index, device) in devices.enumerated() {
            print("[\(index + 1)] \(device.name)")
            print("    ID: \(device.id)")
            print("    Manufacturer: \(device.manufacturer)")
            print("    Channels: \(device.channels)")
            print("    Type: \(deviceType(device))")
            print("    Default: \(device.isDefault ? "✓" : "✗")")
            print("    Bit-Perfect Capable: \(device.isBitPerfectCapable ? "✓" : "✗")")
            
            if !device.supportedSampleRates.isEmpty {
                let rates = device.supportedSampleRates.map { formatSampleRate($0) }.joined(separator: ", ")
                print("    Sample Rates: \(rates)")
            }
            
            if !device.supportedBitDepths.isEmpty {
                let depths = device.supportedBitDepths.map { "\($0)-bit" }.joined(separator: ", ")
                print("    Bit Depths: \(depths)")
            }
            
            print()
        }
    }
    
    static func deviceInfo(_ identifier: String) async throws {
        let manager = AudioDeviceManager()
        
        let device: AudioDevice
        if let deviceID = UInt32(identifier) {
            device = try manager.device(withID: deviceID)
        } else {
            let devices = try manager.enumerateDevices()
            guard let found = devices.first(where: { $0.name.lowercased().contains(identifier.lowercased()) }) else {
                print("Error: Device '\(identifier)' not found")
                return
            }
            device = found
        }
        
        print("🎵 Device Information\n")
        print("Name: \(device.name)")
        print("Manufacturer: \(device.manufacturer)")
        print("UID: \(device.uid)")
        print("ID: \(device.id)")
        print("Channels: \(device.channels)")
        print("Type: \(deviceType(device))")
        print("Default Device: \(device.isDefault ? "Yes" : "No")")
        print("Bit-Perfect Capable: \(device.isBitPerfectCapable ? "Yes" : "No")")
        
        print("\nSupported Sample Rates:")
        if device.supportedSampleRates.isEmpty {
            print("  None detected")
        } else {
            for rate in device.supportedSampleRates {
                print("  • \(formatSampleRate(rate))")
            }
        }
        
        print("\nSupported Bit Depths:")
        if device.supportedBitDepths.isEmpty {
            print("  None detected")
        } else {
            for depth in device.supportedBitDepths {
                print("  • \(depth)-bit")
            }
        }
        
        let sampleRateManager = SampleRateManager()
        if let currentRate = try? sampleRateManager.getCurrentSampleRate(device: device) {
            print("\nCurrent Sample Rate: \(formatSampleRate(currentRate))")
        }
        
        if let availableRates = try? sampleRateManager.getAvailableSampleRates(device: device) {
            if !availableRates.isEmpty && availableRates != device.supportedSampleRates {
                print("\nAvailable Sample Rates (from device):")
                for rate in availableRates {
                    print("  • \(formatSampleRate(rate))")
                }
            }
        }
    }
    
    static func testSampleRate(_ sampleRate: Double) async throws {
        print("🎵 Testing Sample Rate Configuration\n")
        print("Target Sample Rate: \(formatSampleRate(sampleRate))\n")
        
        let manager = AudioDeviceManager()
        let device = try manager.defaultOutputDevice()
        
        print("Using Device: \(device.name)")
        
        let sampleRateManager = SampleRateManager()
        
        let currentRate = try sampleRateManager.getCurrentSampleRate(device: device)
        print("Current Sample Rate: \(formatSampleRate(currentRate))")
        
        let isCompatible = sampleRateManager.validateCompatibility(device: device, sampleRate: sampleRate)
        print("Compatible: \(isCompatible ? "✓ Yes" : "✗ No")")
        
        if !isCompatible {
            print("\nDevice does not support \(formatSampleRate(sampleRate))")
            print("Supported rates: \(device.supportedSampleRates.map { formatSampleRate($0) }.joined(separator: ", "))")
            return
        }
        
        print("\nAttempting to configure device to \(formatSampleRate(sampleRate))...")
        
        do {
            try sampleRateManager.matchDeviceRate(device: device, to: sampleRate)
            
            let newRate = try sampleRateManager.getCurrentSampleRate(device: device)
            print("✓ Success! Device configured to \(formatSampleRate(newRate))")
            
            if abs(newRate - sampleRate) < 0.1 {
                print("✓ Sample rate matches exactly")
            } else {
                print("⚠️  Warning: Sample rate mismatch (requested: \(formatSampleRate(sampleRate)), actual: \(formatSampleRate(newRate)))")
            }
        } catch {
            print("✗ Failed to configure sample rate: \(error.localizedDescription)")
            throw error
        }
    }
    
    static func showDefaultDevice() async throws {
        print("🎵 Default Output Device\n")
        
        let manager = AudioDeviceManager()
        let device = try manager.defaultOutputDevice()
        
        print("Name: \(device.name)")
        print("Manufacturer: \(device.manufacturer)")
        print("ID: \(device.id)")
        print("Channels: \(device.channels)")
        print("Bit-Perfect Capable: \(device.isBitPerfectCapable ? "Yes" : "No")")
        
        let sampleRateManager = SampleRateManager()
        if let currentRate = try? sampleRateManager.getCurrentSampleRate(device: device) {
            print("Current Sample Rate: \(formatSampleRate(currentRate))")
        }
        
        if !device.supportedSampleRates.isEmpty {
            print("\nSupported Sample Rates:")
            for rate in device.supportedSampleRates {
                print("  • \(formatSampleRate(rate))")
            }
        }
    }
    
    static func deviceType(_ device: AudioDevice) -> String {
        if device.isInput && device.isOutput {
            return "Input/Output"
        } else if device.isInput {
            return "Input"
        } else if device.isOutput {
            return "Output"
        } else {
            return "Unknown"
        }
    }
    
    static func formatSampleRate(_ rate: Double) -> String {
        if rate >= 1000 {
            return String(format: "%.1f kHz", rate / 1000)
        } else {
            return String(format: "%.0f Hz", rate)
        }
    }
}
