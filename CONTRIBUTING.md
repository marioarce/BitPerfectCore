# Contributing to BitPerfectCore

Thank you for your interest in contributing to BitPerfectCore! This document provides guidelines and information for contributors.

## Project Status

**Current Phase:** Active Development

BitPerfectCore is an open-source project actively working toward v1.0. We welcome community contributions as we refine the core architecture and expand format support.

## Getting Started

### Prerequisites

- macOS 10.15+ (Catalina)
- Xcode 26.2 (to build for macOS 10.15: later versions require macOS 12 or later as the deployment target)
- Swift 5.9+
- Git
- Familiarity with CoreAudio and audio programming

### Development Setup

1. **Clone the repository:**
```bash
git clone https://github.com/marioarce/BitPerfectCore.git
cd BitPerfectCore
```

2. **Open in Xcode:**
```bash
open Package.swift
```

3. **Build the project:**
```bash
swift build
```

4. **Run tests:**
```bash
swift test
```

## Development Workflow

Every change follows the shared workflow in [.github/WORKFLOW.md](.github/WORKFLOW.md): an issue first, an analysis before code, a peer review, and a merge by the owner.

### Branch Strategy

- `main` - Stable, production-ready code
- `development` - Integration branch: every pull request goes here
- `<type>/<short-description>` - Work branches, named with the commit type: `feature/…`, `fix/…`, `perf/…`, `docs/…`, `chore/…` (see [.github/COMMIT_GUIDELINES.md](.github/COMMIT_GUIDELINES.md#branches))

### Workflow Steps

1. **Create a branch from an up-to-date `development`:**
```bash
git checkout development
git pull --ff-only
git checkout -b feature/your-feature-name
```

2. **Make your changes:**
- Write clean, documented code
- Follow [.github/CODING_STANDARDS.md](.github/CODING_STANDARDS.md)
- Add tests for new functionality

3. **Commit your changes**, file by file or by group of files with the same purpose (no bulk commits):
```bash
git add Sources/BitPerfectCore/Decoder/YourFile.swift
git commit -m "feat(decoder): add your feature description"
```

4. **Push and create a PR to `development`:**
```bash
git push -u origin feature/your-feature-name
```

## Coding Standards

The shared standards in [.github/CODING_STANDARDS.md](.github/CODING_STANDARDS.md) apply first. The notes below add what is specific to BitPerfectCore.

### Swift Style Guide

We follow the [Swift API Design Guidelines](https://swift.org/documentation/api-design-guidelines/) with these additions:

**Naming:**
- Use clear, descriptive names
- Prefer clarity over brevity
- Use camelCase for properties and methods
- Use PascalCase for types

**Example:**
```swift
// Good
func configureAudioDevice(withSampleRate sampleRate: Double) throws

// Avoid
func cfgDev(sr: Double) throws
```

**Code Organization:**
- Group related functionality with `// MARK: -`
- Order: properties, initializers, public methods, private methods
- Keep files focused and under 500 lines when possible

**Documentation:**
- All public APIs must have documentation comments
- Use DocC format for documentation
- Include usage examples for complex APIs

**Example:**
```swift
/// Configures the audio device for bit-perfect playback.
///
/// This method sets the device sample rate and configures the audio
/// stream for exclusive access to ensure bit-perfect output.
///
/// - Parameters:
///   - device: The audio device to configure
///   - sampleRate: The desired sample rate in Hz
/// - Throws: `BitPerfectError.deviceNotAvailable` if the device cannot be accessed
/// - Returns: The configured audio stream
func configure(device: AudioDevice, sampleRate: Double) throws -> AudioStream
```

### Code Quality

**Requirements:**
- All code must compile without warnings
- All tests must pass
- New features must include unit tests
- Code coverage should not decrease
- No force unwrapping (`!`) in production code
- Proper error handling (no `try!`)

**Performance:**
- The render callback only copies memory: no locks, allocations, I/O, logging or Swift objects
- Minimize allocations in hot paths
- Profile performance-critical code
- Document performance characteristics

## Testing

### Test Requirements

- **Unit Tests:** Test individual components in isolation
- **Integration Tests:** Test component interactions
- **Performance Tests:** Verify performance targets
- **Validation Tests:** Verify bit-perfect output

### Writing Tests

```swift
import XCTest
@testable import BitPerfectCore

final class AudioDeviceManagerTests: XCTestCase {
    var deviceManager: AudioDeviceManager!
    
    override func setUp() {
        super.setUp()
        deviceManager = AudioDeviceManager()
    }
    
    func testEnumerateDevices() throws {
        let devices = deviceManager.enumerateDevices()
        XCTAssertFalse(devices.isEmpty, "Should find at least one audio device")
    }
    
    func testDefaultDevice() throws {
        let device = deviceManager.defaultDevice()
        XCTAssertNotNil(device, "Should have a default audio device")
    }
}
```

### Running Tests

```bash
# Run all tests
swift test

# Run specific test
swift test --filter AudioDeviceManagerTests

# Run with coverage
swift test --enable-code-coverage
```

## Commit Message Format

We use [Conventional Commits](https://www.conventionalcommits.org/) format. The full rules, including commit size and the `Refs` footer, are in [.github/COMMIT_GUIDELINES.md](.github/COMMIT_GUIDELINES.md).

```
<type>(<scope>): <subject>

<body>

<footer>
```

### Types

- `feat:` - New feature
- `fix:` - Bug fix
- `perf:` - Performance improvements
- `refactor:` - Code refactoring
- `test:` - Test additions or changes
- `docs:` - Documentation changes
- `build:` - Package and build settings
- `ci:` - CI workflows
- `chore:` - Anything else that does not change the product
- `style:` - Code style changes (formatting, etc.)

### Examples

```
feat(decoder): add FLAC decoder implementation

Implement FLAC decoder using libFLAC for lossless audio playback.
Includes support for all FLAC bit depths and sample rates.

Refs #42
```

```
fix(renderer): prevent buffer underrun on device change

Fixed race condition when switching audio devices that could
cause buffer underruns and audio glitches.
```

## Pull Request Process

### Before Submitting

- [ ] Code compiles without warnings
- [ ] All tests pass
- [ ] New tests added for new features
- [ ] Documentation updated
- [ ] CHANGELOG.md updated (if applicable)
- [ ] Code follows style guidelines
- [ ] Commit messages follow format

### PR Template

Pull requests use the shared template in [.github/pull_request_template.md](.github/pull_request_template.md), which GitHub fills in when a pull request is opened.

### Review Process

1. Submit PR to `development` with the template filled in
2. Automated tests run
3. Peer review: findings and a verdict on the PR
4. Address feedback, with a reply to every comment
5. Approval, then the owner merges

## Areas for Contribution

### High Priority

- Bit-perfect verification at the DAC (loopback capture compared with the file)
- Testing on more DACs, digital outputs and older Macs
- Unit test coverage
- Performance measurements (CPU, latency)

### Medium Priority

- DSD (DSF, DFF), APE and WavPack support
- Device capability profiles for S/PDIF outputs
- Documentation improvements

### Future Enhancements

- Multi-channel audio support
- Native DSD playback
- Plugin architecture
- Cross-platform support
- Audio analysis tools

## Communication

### Channels

- **GitHub Issues:** Bug reports and feature requests
- **GitHub Discussions:** General questions and ideas
- **Pull Requests:** Code contributions

### Issue Reporting

**Bug Report Template:**
```markdown
**Description:**
Clear description of the bug

**Steps to Reproduce:**
1. Step one
2. Step two
3. ...

**Expected Behavior:**
What should happen

**Actual Behavior:**
What actually happens

**Environment:**
- macOS version:
- Xcode version:
- BitPerfectCore version:
- Audio device:

**Additional Context:**
Any other relevant information
```

**Feature Request Template:**
```markdown
**Feature Description:**
Clear description of the proposed feature

**Use Case:**
Why is this feature needed?

**Proposed Solution:**
How should it work?

**Alternatives Considered:**
Other approaches considered

**Additional Context:**
Any other relevant information
```

## Code of Conduct

### Our Pledge

We are committed to providing a welcoming and inclusive environment for all contributors, regardless of background or experience level.

### Expected Behavior

- Be respectful and considerate
- Welcome newcomers and help them learn
- Accept constructive criticism gracefully
- Focus on what's best for the project
- Show empathy toward others

### Unacceptable Behavior

- Harassment or discrimination
- Trolling or insulting comments
- Personal or political attacks
- Publishing others' private information
- Other unprofessional conduct

### Enforcement

Violations may result in temporary or permanent ban from the project. Report issues to the maintainer.

## License

By contributing to BitPerfectCore, you agree that your contributions will be licensed under the MIT License.

## Recognition

Contributors will be recognized in:
- CONTRIBUTORS.md file
- Release notes
- Project documentation

## Questions?

If you have questions about contributing:
- Check existing documentation
- Search closed issues
- Open a new discussion on GitHub

## Thank You!

Your contributions help make BitPerfectCore better for everyone. We appreciate your time and effort!

---

**Maintainer:** Mario Alberto Arce  
**Last Updated:** June 2026  
**Project Status:** Active Development (v0.5.0)
