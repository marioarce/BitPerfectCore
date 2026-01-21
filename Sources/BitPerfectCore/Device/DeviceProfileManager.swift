import Foundation
import CoreData

/// Manager for device profiles with Core Data persistence
/// Handles CRUD operations, queries, and migration from legacy cache
public class DeviceProfileManager {
    
    // MARK: - Properties
    
    private let persistentContainer: NSPersistentContainer
    private let context: NSManagedObjectContext
    
    // MARK: - Singleton
    
    public static let shared = DeviceProfileManager()
    
    // MARK: - Initialization
    
    private init() {
        // Create managed object model programmatically
        let model = NSManagedObjectModel()
        model.entities = [DeviceProfile.entityDescription()]
        
        // Create persistent container
        persistentContainer = NSPersistentContainer(name: "BitPerfectCore", managedObjectModel: model)
        
        // Load persistent stores
        persistentContainer.loadPersistentStores { description, error in
            if let error = error {
                print("⚠️ Failed to load Core Data store: \(error)")
            } else {
                print("✅ Core Data store loaded: \(description.url?.lastPathComponent ?? "unknown")")
            }
        }
        
        // Use view context
        context = persistentContainer.viewContext
        context.automaticallyMergesChangesFromParent = true
    }
    
    // MARK: - CRUD Operations
    
    /// Get profile for a specific device
    public func getProfile(for device: AudioDevice) -> DeviceProfile? {
        return getProfile(deviceUID: device.uid)
    }
    
    /// Get profile by device UID
    public func getProfile(deviceUID: String) -> DeviceProfile? {
        let request = DeviceProfile.fetchRequest()
        request.predicate = NSPredicate(format: "deviceUID == %@", deviceUID)
        request.fetchLimit = 1
        
        do {
            let results = try context.fetch(request)
            return results.first
        } catch {
            print("⚠️ Failed to fetch device profile: \(error)")
            return nil
        }
    }
    
    /// Create a new profile for a device
    @discardableResult
    public func createProfile(for device: AudioDevice) -> DeviceProfile {
        let profile = DeviceProfile(context: context)
        profile.deviceUID = device.uid
        profile.modelUID = device.modelUID
        profile.friendlyName = nil
        profile.verifiedMaxSampleRate = 0.0
        profile.outputType = device.outputType
        profile.lastVerified = nil
        profile.notes = nil
        profile.createdAt = Date()
        profile.updatedAt = Date()
        
        do {
            try context.save()
            print("✅ Created device profile for: \(device.name)")
        } catch {
            print("⚠️ Failed to create device profile: \(error)")
        }
        
        return profile
    }
    
    /// Save changes to a profile
    public func saveProfile(_ profile: DeviceProfile) throws {
        profile.updatedAt = Date()
        try context.save()
        print("✅ Saved device profile: \(profile.deviceUID)")
    }
    
    /// Delete a profile
    public func deleteProfile(deviceUID: String) throws {
        guard let profile = getProfile(deviceUID: deviceUID) else {
            throw BitPerfectError.operationFailed("Profile not found")
        }
        
        context.delete(profile)
        try context.save()
        print("✅ Deleted device profile: \(deviceUID)")
    }
    
    // MARK: - Query Operations
    
    /// Get all device profiles
    public func allProfiles() -> [DeviceProfile] {
        let request = DeviceProfile.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(key: "updatedAt", ascending: false)]
        
        do {
            return try context.fetch(request)
        } catch {
            print("⚠️ Failed to fetch all profiles: \(error)")
            return []
        }
    }
    
    /// Get profiles that need verification
    public func profilesNeedingVerification() -> [DeviceProfile] {
        let request = DeviceProfile.fetchRequest()
        request.predicate = NSPredicate(format: "verifiedMaxSampleRate == 0 OR lastVerified == nil")
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        
        do {
            return try context.fetch(request)
        } catch {
            print("⚠️ Failed to fetch profiles needing verification: \(error)")
            return []
        }
    }
    
    /// Get profiles for a specific output type
    public func profilesForOutputType(_ type: DeviceProfile.OutputType) -> [DeviceProfile] {
        let request = DeviceProfile.fetchRequest()
        request.predicate = NSPredicate(format: "outputTypeRaw == %@", type.rawValue)
        request.sortDescriptors = [NSSortDescriptor(key: "updatedAt", ascending: false)]
        
        do {
            return try context.fetch(request)
        } catch {
            print("⚠️ Failed to fetch profiles for output type: \(error)")
            return []
        }
    }
    
    // MARK: - Verification Status
    
    /// Check if a device needs verification
    public func needsVerification(_ device: AudioDevice) -> Bool {
        // Check if profile exists
        guard let profile = getProfile(for: device) else {
            // No profile exists - create one and mark as needing verification
            return true
        }
        
        return profile.needsVerification
    }
    
    /// Mark device as verified with max sample rate
    public func markAsVerified(_ device: AudioDevice, maxRate: Double, friendlyName: String? = nil) throws {
        var profile = getProfile(for: device)
        
        // Create profile if it doesn't exist
        if profile == nil {
            profile = createProfile(for: device)
        }
        
        guard let profile = profile else {
            throw BitPerfectError.operationFailed("Failed to create or retrieve profile")
        }
        
        profile.verifiedMaxSampleRate = maxRate
        profile.lastVerified = Date()
        
        if let name = friendlyName, !name.isEmpty {
            profile.friendlyName = name
        }
        
        try saveProfile(profile)
        
        print("✅ Marked device as verified: \(device.name) - Max rate: \(maxRate)Hz")
    }
    
    // MARK: - Migration
    
    /// Migrate from legacy deviceLimitations cache
    public func migrateFromLegacyCache(_ cache: [String: Double]) throws {
        print("🔄 Migrating \(cache.count) devices from legacy cache...")
        
        var migratedCount = 0
        
        for (deviceUID, maxRate) in cache {
            // Check if profile already exists
            if getProfile(deviceUID: deviceUID) != nil {
                print("   ⏭️  Profile already exists for: \(deviceUID)")
                continue
            }
            
            // Create new profile from legacy data
            let profile = DeviceProfile(context: context)
            profile.deviceUID = deviceUID
            profile.modelUID = nil
            profile.friendlyName = nil
            profile.verifiedMaxSampleRate = maxRate
            profile.outputType = .unknown
            profile.lastVerified = nil
            profile.notes = "Migrated from automatic detection"
            profile.createdAt = Date()
            profile.updatedAt = Date()
            
            migratedCount += 1
            print("   ✅ Migrated: \(deviceUID) - Max rate: \(maxRate)Hz")
        }
        
        if migratedCount > 0 {
            try context.save()
            print("✅ Migration complete: \(migratedCount) devices migrated")
        } else {
            print("✅ Migration complete: No new devices to migrate")
        }
    }
    
    // MARK: - Helper Methods
    
    /// Get or create profile for device
    public func getOrCreateProfile(for device: AudioDevice) -> DeviceProfile {
        if let existing = getProfile(for: device) {
            return existing
        }
        return createProfile(for: device)
    }
    
    /// Update profile's friendly name
    public func updateFriendlyName(_ name: String?, for device: AudioDevice) throws {
        let profile = getOrCreateProfile(for: device)
        profile.friendlyName = name
        try saveProfile(profile)
    }
    
    /// Update profile's notes
    public func updateNotes(_ notes: String?, for device: AudioDevice) throws {
        let profile = getOrCreateProfile(for: device)
        profile.notes = notes
        try saveProfile(profile)
    }
    
    // MARK: - Debugging
    
    /// Print all profiles (for debugging)
    public func printAllProfiles() {
        let profiles = allProfiles()
        print("📋 Device Profiles (\(profiles.count)):")
        for profile in profiles {
            print("   • \(profile.friendlyName ?? profile.deviceUID)")
            print("     Type: \(profile.outputType.rawValue)")
            print("     Max Rate: \(profile.effectiveMaxSampleRate?.description ?? "Not verified")")
            print("     Last Verified: \(profile.lastVerified?.description ?? "Never")")
        }
    }
}
