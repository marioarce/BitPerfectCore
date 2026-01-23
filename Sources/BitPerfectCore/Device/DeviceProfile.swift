import Foundation
import CoreData

/// Device profile entity for storing verified device capabilities
/// This is especially important for S/PDIF devices that cannot report their actual sink capabilities
@objc(DeviceProfile)
public class DeviceProfile: NSManagedObject {
    @NSManaged public var deviceUID: String
    @NSManaged public var modelUID: String?
    @NSManaged public var friendlyName: String?
    @NSManaged public var verifiedMaxSampleRate: Double
    @NSManaged public var outputTypeRaw: String
    @NSManaged public var lastVerified: Date?
    @NSManaged public var notes: String?
    @NSManaged public var createdAt: Date
    @NSManaged public var updatedAt: Date
}

// MARK: - Swift Extensions

extension DeviceProfile {
    /// Output type enum for device classification
    public enum OutputType: String, CaseIterable {
        case builtInSpeakers = "Built-in Speakers"
        case builtInHeadphones = "Headphone Jack"
        case usbDAC = "USB DAC"
        case hdmi = "HDMI"
        case airPlay = "AirPlay"
        case spdifOptical = "S/PDIF (Optical)"
        case spdifCoaxial = "S/PDIF (Coaxial)"
        case unknown = "Unknown"
        
        /// Whether this output type is S/PDIF (Toslink or Coaxial)
        public var isSPDIF: Bool {
            self == .spdifOptical || self == .spdifCoaxial
        }
        
        /// Whether this output type requires capability verification
        public var requiresVerification: Bool {
            // S/PDIF devices cannot report sink capabilities
            isSPDIF
        }
    }
    
    /// Computed property for output type
    public var outputType: OutputType {
        get { OutputType(rawValue: outputTypeRaw) ?? .unknown }
        set { outputTypeRaw = newValue.rawValue }
    }
    
    /// Effective max sample rate (nil if not verified)
    public var effectiveMaxSampleRate: Double? {
        verifiedMaxSampleRate > 0 ? verifiedMaxSampleRate : nil
    }
    
    /// Whether this device needs verification
    public var needsVerification: Bool {
        verifiedMaxSampleRate == 0 || lastVerified == nil
    }
    
    /// Whether this device is S/PDIF
    public var isSPDIF: Bool {
        outputType.isSPDIF
    }
}

// MARK: - Fetch Request

extension DeviceProfile {
    @nonobjc public class func fetchRequest() -> NSFetchRequest<DeviceProfile> {
        return NSFetchRequest<DeviceProfile>(entityName: "DeviceProfile")
    }
}

// MARK: - Core Data Model Definition

extension DeviceProfile {
    /// Create the Core Data entity description for DeviceProfile
    static func entityDescription() -> NSEntityDescription {
        let entity = NSEntityDescription()
        entity.name = "DeviceProfile"
        entity.managedObjectClassName = NSStringFromClass(DeviceProfile.self)
        
        // Device UID (required, indexed)
        let deviceUID = NSAttributeDescription()
        deviceUID.name = "deviceUID"
        deviceUID.attributeType = .stringAttributeType
        deviceUID.isOptional = false
        
        // Model UID (optional)
        let modelUID = NSAttributeDescription()
        modelUID.name = "modelUID"
        modelUID.attributeType = .stringAttributeType
        modelUID.isOptional = true
        
        // Friendly Name (optional)
        let friendlyName = NSAttributeDescription()
        friendlyName.name = "friendlyName"
        friendlyName.attributeType = .stringAttributeType
        friendlyName.isOptional = true
        
        // Verified Max Sample Rate (required, default 0 = not verified)
        let verifiedMaxSampleRate = NSAttributeDescription()
        verifiedMaxSampleRate.name = "verifiedMaxSampleRate"
        verifiedMaxSampleRate.attributeType = .doubleAttributeType
        verifiedMaxSampleRate.isOptional = false
        verifiedMaxSampleRate.defaultValue = 0.0
        
        // Output Type Raw (required)
        let outputTypeRaw = NSAttributeDescription()
        outputTypeRaw.name = "outputTypeRaw"
        outputTypeRaw.attributeType = .stringAttributeType
        outputTypeRaw.isOptional = false
        outputTypeRaw.defaultValue = OutputType.unknown.rawValue
        
        // Last Verified (optional)
        let lastVerified = NSAttributeDescription()
        lastVerified.name = "lastVerified"
        lastVerified.attributeType = .dateAttributeType
        lastVerified.isOptional = true
        
        // Notes (optional)
        let notes = NSAttributeDescription()
        notes.name = "notes"
        notes.attributeType = .stringAttributeType
        notes.isOptional = true
        
        // Created At (required)
        let createdAt = NSAttributeDescription()
        createdAt.name = "createdAt"
        createdAt.attributeType = .dateAttributeType
        createdAt.isOptional = false
        
        // Updated At (required)
        let updatedAt = NSAttributeDescription()
        updatedAt.name = "updatedAt"
        updatedAt.attributeType = .dateAttributeType
        updatedAt.isOptional = false
        
        entity.properties = [
            deviceUID,
            modelUID,
            friendlyName,
            verifiedMaxSampleRate,
            outputTypeRaw,
            lastVerified,
            notes,
            createdAt,
            updatedAt
        ]
        
        // Add index for deviceUID for faster lookups
        let deviceUIDIndex = NSFetchIndexDescription(name: "deviceUIDIndex", elements: [
            NSFetchIndexElementDescription(property: deviceUID, collationType: .binary)
        ])
        entity.indexes = [deviceUIDIndex]
        
        return entity
    }
}
