# Security Policy

## Supported Versions

BitPerfectCore is currently in early development. Security updates will be provided for supported versions once the project reaches stable release.

| Version | Supported          |
| ------- | ------------------ |
| 0.x.x   | :construction: Development |
| 1.x.x   | :white_check_mark: Planned (Q4 2026) |

## Reporting a Vulnerability

We take security seriously. If you discover a security vulnerability in BitPerfectCore, please report it responsibly.

### How to Report

**During Private Development (Current):**
- Contact the maintainer directly via GitHub
- Do not open public issues for security vulnerabilities

**After Public Release:**
- Email: [To be provided when project goes public]
- Include detailed description of the vulnerability
- Provide steps to reproduce if possible
- Allow reasonable time for response and fix

### What to Expect

1. **Acknowledgment:** Within 48 hours
2. **Assessment:** Within 1 week
3. **Fix Timeline:** Depends on severity
4. **Disclosure:** Coordinated disclosure after fix is available

### Security Best Practices

BitPerfectCore follows these security practices:

- **No network access** - Audio engine is local only
- **Sandboxed operation** - Works within macOS sandbox
- **Memory safety** - Swift's memory safety features
- **Input validation** - All inputs validated
- **Error handling** - Proper error handling throughout
- **Minimal permissions** - Only required audio permissions

### Scope

Security considerations for BitPerfectCore:

**In Scope:**
- Audio file parsing vulnerabilities
- Memory safety issues
- Resource exhaustion attacks
- Privilege escalation
- Information disclosure

**Out of Scope:**
- Social engineering
- Physical access attacks
- Denial of service via network (no network access)
- Issues in third-party dependencies (report to them)

## Security Updates

Security updates will be released as patch versions and announced via:
- GitHub Security Advisories
- Release notes
- Project README

## Responsible Disclosure

We believe in responsible disclosure and will:
- Acknowledge security researchers
- Provide credit in release notes (if desired)
- Work with reporters to understand and fix issues
- Coordinate disclosure timing

Thank you for helping keep BitPerfectCore secure!

---

**Last Updated:** January 16, 2026  
**Status:** Private Development
