import Foundation
import BitPerfectCore
import AVFoundation
import Combine

@main
struct BitPerfectCLI {
    static func main() {
        let arguments = CommandLine.arguments
        
        guard arguments.count > 1 else {
            printUsage()
            return
        }
        
        let command = arguments[1]
        
        do {
            switch command {
            case "devices", "list":
                try listDevices()
            case "info":
                guard arguments.count > 2 else {
                    print("Error: Device name or ID required")
                    print("Usage: BitPerfectCLI info <device-name-or-id>")
                    return
                }
                try deviceInfo(arguments[2])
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
                try testSampleRate(sampleRate)
            case "play":
                guard arguments.count > 2 else {
                    print("Error: Audio file path required")
                    print("Usage: BitPerfectCLI play <file-path>")
                    return
                }
                playAudio(arguments[2])
            case "playlist":
                let files = Array(arguments.dropFirst(2))
                guard !files.isEmpty else {
                    print("Error: At least one audio file required")
                    print("Usage: BitPerfectCLI playlist <file1> <file2> ...")
                    return
                }
                playPlaylist(files)
            case "default":
                try showDefaultDevice()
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
            play <file>                Play an audio file
            playlist <files...>        Play files in order, gapless when they share a format
            default                    Show default output device
            help                       Show this help message
            version                    Show version information
        
        Examples:
            BitPerfectCLI devices
            BitPerfectCLI info "Built-in Output"
            BitPerfectCLI test-samplerate 96000
            BitPerfectCLI play /path/to/audio.wav
            BitPerfectCLI playlist track1.flac track2.flac track3.flac
            BitPerfectCLI default
        """)
    }
    
    static func printVersion() {
        print("BitPerfectCLI v\(BPCInfo.version)")
        print("BitPerfectCore: bit-perfect playback engine for macOS")
        print("Part of the Perfecta ecosystem")
    }
    
    static func playAudio(_ path: String) {
        print("🎵 Playing Audio File\n")
        
        let url = URL(fileURLWithPath: path)
        
        guard FileManager.default.fileExists(atPath: path) else {
            print("Error: File not found at path: \(path)")
            return
        }
        
        print("File: \(url.lastPathComponent)")
        print("Path: \(path)\n")
        
        let engine = BitPerfectEngine()
        let detector = FormatDetector()
        let format = detector.detectFormat(url: url)
        
        print("Format: \(format.rawValue) \(format.isLossless ? "(Lossless)" : "(Lossy)")")
        
        guard detector.isSupported(format: format) else {
            print("\n❌ Error: Unsupported format")
            print("BitPerfectCore only supports lossless formats: WAV, AIFF, FLAC, ALAC")
            return
        }
        
        guard let decoder = detector.decoder(for: format) else {
            print("\n❌ Error: No decoder available for \(format.rawValue)")
            return
        }
        
        let metadata: AudioMetadata
        do {
            metadata = try decoder.metadata(from: url)
        } catch {
            print("\n❌ Error loading metadata: \(error.localizedDescription)")
            return
        }
        
        if let title = metadata.title {
            print("Title: \(title)")
        }
        if let artist = metadata.artist {
            print("Artist: \(artist)")
        }
        if let album = metadata.album {
            print("Album: \(album)")
        }
        if let year = metadata.year {
            print("Year: \(year)")
        }
        
        let manager = AudioDeviceManager()
        let device: AudioDevice
        do {
            device = try manager.defaultOutputDevice()
        } catch {
            print("\n❌ Error: \(error.localizedDescription)")
            return
        }
        
        print("\nUsing Device: \(device.name)")
        print("Manufacturer: \(device.manufacturer)")
        
        print("\nAudio Format:")
        print("  Sample Rate: \(formatSampleRate(metadata.sampleRate))")
        print("  Bit Depth: \(metadata.bitDepth > 0 ? "\(metadata.bitDepth)-bit" : "unknown")")
        print("  Channels: \(metadata.channels)")
        print("  Duration: \(formatDuration(metadata.duration))")
        
        let sampleRateManager = SampleRateManager()
        let currentRate: Double
        do {
            currentRate = try sampleRateManager.getCurrentSampleRate(device: device)
        } catch {
            print("\n❌ Error getting sample rate: \(error.localizedDescription)")
            return
        }
        print("\nDevice Sample Rate: \(formatSampleRate(currentRate))")
        
        if device.supports(sampleRate: metadata.sampleRate) {
            print("✓ The device supports the file's sample rate; the engine will switch to it")
        } else {
            let maxRate = device.supportedSampleRates.max() ?? 0
            print("⚠️  The device does not support \(formatSampleRate(metadata.sampleRate)) (highest: \(formatSampleRate(maxRate)))")
            print("   The engine will convert the sample rate, so this playback will not be bit-perfect")
        }
        
        print("\n▶️  Starting playback...")
        print("Press Ctrl+C to stop\n")
        
        var started = false
        engine.play(url: url, useExclusiveMode: true) { error in
            if let error = error {
                print("\n❌ Playback error: \(error.localizedDescription)")
                return
            }
            started = true
            
            if let status = engine.playbackStatus {
                print("\(status.isBitPerfect ? "✓" : "⚠️ ") \(status.summary)")
                print("   File:   \(describe(status.source))")
                print("   Output: \(describe(status.device))")
                for note in status.notes {
                    print("   Note: \(note)")
                }
            } else if engine.isExclusiveMode {
                print("✓ Exclusive mode enabled")
            } else {
                print("⚠️  Shared mode (system mixer in the path)")
            }
        }
        guard started else { return }
        
        // The engine reports on the main queue, so run it until the track ends or fails
        var done = false
        let stateObserver = engine.statePublisher.sink { state in
            if state == .finished {
                print("\n✓ Playback complete")
                done = true
            }
        }
        let errorObserver = engine.errorPublisher.sink { error in
            print("\n❌ \(error.localizedDescription)")
            done = true
        }
        while !done {
            _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.25))
        }
        stateObserver.cancel()
        errorObserver.cancel()
        engine.stop()
    }
    
    static func formatDuration(_ seconds: Double) -> String {
        let minutes = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", minutes, secs)
    }
    
    static func playPlaylist(_ filePaths: [String]) {
        print("🎵 Playing Playlist\n")
        
        var urls: [URL] = []
        var totalDuration: TimeInterval = 0
        let detector = FormatDetector()
        
        print("Loading tracks...")
        for path in filePaths {
            let url = URL(fileURLWithPath: path)
            
            guard FileManager.default.fileExists(atPath: path) else {
                print("⚠️  Skipping: File not found - \(url.lastPathComponent)")
                continue
            }
            
            let format = detector.detectFormat(url: url)
            guard detector.isSupported(format: format), let decoder = detector.decoder(for: format) else {
                print("⚠️  Skipping: Unsupported format - \(url.lastPathComponent)")
                continue
            }
            
            do {
                let metadata = try decoder.metadata(from: url)
                let depth = metadata.bitDepth > 0 ? "\(metadata.bitDepth)-bit" : "unknown depth"
                urls.append(url)
                totalDuration += metadata.duration
                print("  \(urls.count). \(metadata.title ?? url.deletingPathExtension().lastPathComponent) [\(metadata.format), \(depth), \(formatSampleRate(metadata.sampleRate))] (\(formatDuration(metadata.duration)))")
            } catch {
                print("⚠️  Skipping: Failed to load - \(url.lastPathComponent)")
            }
        }
        
        guard !urls.isEmpty else {
            print("\n❌ No valid tracks to play")
            return
        }
        
        print("\n📋 Playlist: \(urls.count) tracks")
        print("Total Duration: \(formatDuration(totalDuration))")
        print("Tracks of the same format follow each other with no gap; a change of format reconfigures the output between tracks.")
        print("\n▶️  Starting playback...")
        print("Press Ctrl+C to stop\n")
        
        let engine = BitPerfectEngine()
        var index = 0
        var done = false
        
        // Each time a track starts, report it and set the one after it
        let trackObserver = engine.trackChangePublisher.sink { change in
            let how: String
            switch change.transition {
            case .started:
                index = 0
                how = ""
            case .gapless:
                index += 1
                how = " (no gap)"
            case .reconfigured:
                index += 1
                how = " (output reconfigured for its format)"
            }
            print("▶️  \(index + 1)/\(urls.count): \(change.url.lastPathComponent)\(how)")
            if let status = engine.playbackStatus {
                print("   \(status.isBitPerfect ? "✓" : "⚠️ ") \(status.summary)")
                for note in status.notes {
                    print("   Note: \(note)")
                }
            }
            let following = index + 1 < urls.count ? urls[index + 1] : nil
            do {
                try engine.setNextTrack(url: following)
            } catch {
                print("⚠️  Cannot queue \(following?.lastPathComponent ?? "the next track"): \(error.localizedDescription)")
            }
        }
        let stateObserver = engine.statePublisher.sink { state in
            if state == .finished {
                print("\n✓ Playlist complete")
                done = true
            }
        }
        let errorObserver = engine.errorPublisher.sink { error in
            print("\n❌ \(error.localizedDescription)")
            done = true
        }
        
        var started = false
        engine.play(url: urls[0], useExclusiveMode: true) { error in
            if let error = error {
                print("\n❌ Playback error: \(error.localizedDescription)")
            } else {
                started = true
            }
        }
        
        // The engine reports on the main queue, so run it until the last track ends or fails
        while started && !done {
            _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.25))
        }
        trackObserver.cancel()
        stateObserver.cancel()
        errorObserver.cancel()
        engine.stop()
    }
    
    static func listDevices() throws {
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
    
    static func deviceInfo(_ identifier: String) throws {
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
    
    static func testSampleRate(_ sampleRate: Double) throws {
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
            
            if abs(newRate - sampleRate) < AudioConstants.sampleRateComparisonTolerance {
                print("✓ Sample rate matches exactly")
            } else {
                print("⚠️  Warning: Sample rate mismatch (requested: \(formatSampleRate(sampleRate)), actual: \(formatSampleRate(newRate)))")
            }
        } catch {
            print("✗ Failed to configure sample rate: \(error.localizedDescription)")
            throw error
        }
    }
    
    static func showDefaultDevice() throws {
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
    
    static func describe(_ format: PlaybackStatus.Format) -> String {
        let depth = format.bitDepth.map { "\($0)-bit" } ?? "unknown bit depth"
        return "\(formatSampleRate(format.sampleRate)) / \(depth)"
    }
    
    static func formatSampleRate(_ rate: Double) -> String {
        if rate >= 1000 {
            return String(format: "%.1f kHz", rate / 1000)
        } else {
            return String(format: "%.0f Hz", rate)
        }
    }
}
