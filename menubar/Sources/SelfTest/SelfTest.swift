// Dependency-free self test (the CLT toolchain here ships neither XCTest
// nor swift-testing). Run with: swift run SelfTest
import Foundation
import VPNCore

final class SelfTest {
    var failures = 0

    func check(_ condition: Bool, _ name: String) {
        if condition {
            print("PASS \(name)")
        } else {
            failures += 1
            print("FAIL \(name)")
        }
    }

    func makeRelease(_ tag: String, asset: Bool, checksum: Bool = false) -> GitHubRelease {
        var assets: [GitHubAsset] = []
        if asset {
            assets.append(GitHubAsset(name: "AucklandVPN.zip", browser_download_url: "https://example.com/\(tag)/AucklandVPN.zip"))
        }
        if checksum {
            assets.append(GitHubAsset(name: "AucklandVPN.zip.sha256", browser_download_url: "https://example.com/\(tag)/AucklandVPN.zip.sha256"))
        }
        return GitHubRelease(
            tag_name: tag, html_url: "https://example.com/\(tag)",
            assets: assets
        )
    }

    func runTests() async {
        // MARK: - Status parsing (mirrors real `auckland-vpn status` output)

        check(VPNStatus.parse("Not connected.\n") == .disconnected(lastError: nil), "status: disconnected")
        check(
            VPNStatus.parse("Not connected.\nLast attempt failed: Connection failed: Authentication failure\n")
                == .disconnected(lastError: "Connection failed: Authentication failure"),
            "status: disconnected with last error"
        )
        check(VPNStatus.parse("Connecting... (pid 30154)\n") == .connecting(pid: 30154), "status: connecting")
        check(
            VPNStatus.parse("Failed: authentication loop (pid 30154, repeated token challenges, no tunnel) — run: auckland-vpn stop\n")
                == .failedAuthentication(pid: 30154),
            "status: failed authentication loop"
        )
        check(
            VPNStatus.parse("Connected as abc123 (pid 30154, IP 10.0.0.5).\n")
                == .connected(user: "abc123", pid: 30154, ip: "10.0.0.5"),
            "status: connected with IP"
        )
        check(
            VPNStatus.parse("Connected as abc123 (pid 42).\n") == .connected(user: "abc123", pid: 42, ip: nil),
            "status: connected without IP"
        )

        // MARK: - Doctor parsing

        let doctorOut = """
        OK   openconnect found at /opt/homebrew/bin/openconnect
        FIX  privileged helper missing — run: auckland-vpn setup-sudo
        INFO no log yet — nothing has connected.
        1 check(s) need fixing (see FIX lines above).
        All checks passed.
        """
        let doctorChecks = DoctorCheck.parse(doctorOut)
        check(doctorChecks.count == 3, "doctor: 3 checks, summaries skipped")
        check(
            doctorChecks[0].kind == .ok && doctorChecks[1].kind == .fix && doctorChecks[2].kind == .info,
            "doctor: kinds"
        )

        // MARK: - Paths

        check(
            VPNPaths.logFile == "/private/var/log/auckland-vpn/auckland-vpn.log",
            "paths: logFile points to hardened log dir"
        )
        check(
            VPNPaths.openconnectCandidates == ["/opt/homebrew/bin/openconnect", "/usr/local/bin/openconnect"],
            "paths: openconnectCandidates"
        )
        check(
            VPNPaths.releasesAPIURL(for: "octo/repo").absoluteString
                == "https://api.github.com/repos/octo/repo/releases?per_page=30",
            "paths: releasesAPIURL(for:) uses repo param"
        )

        // MARK: - Versions

        check(compareVersions("1.10.0", "1.9.0") == .orderedDescending, "versions: 1.10 > 1.9")
        check(compareVersions("1.0.0", "1.0.0") == .orderedSame, "versions: equal")
        check(compareVersions("1.0", "1.0.0") == .orderedSame, "versions: 1.0 == 1.0.0")
        check(compareVersions("1.2.3-beta.1", "1.2.3") == .orderedSame, "versions: strips prerelease suffix")
        check(compareVersions("2.0", "2.0.1") == .orderedAscending, "versions: shorter is smaller when trailing non-zero")

        let releases = [
            makeRelease("menubar-v1.0.0", asset: true),
            makeRelease("menubar-v1.2.0", asset: false), // no asset: skipped
            makeRelease("menubar-v1.1.0", asset: true, checksum: true),
            makeRelease("something-else", asset: true),
        ]
        let picked = selectAppUpdate(
            releases: releases, tagPrefix: "menubar-v",
            assetName: "AucklandVPN.zip", currentVersion: "1.0.0"
        )
        check(picked?.version == "1.1.0", "updater: picks newest tagged release that has the asset")
        check(
            picked?.checksumURL?.absoluteString == "https://example.com/menubar-v1.1.0/AucklandVPN.zip.sha256",
            "updater: picks up .sha256 checksum asset URL when present"
        )
        let pickedNoChecksum = selectAppUpdate(
            releases: [makeRelease("menubar-v1.1.0", asset: true, checksum: false)],
            tagPrefix: "menubar-v",
            assetName: "AucklandVPN.zip",
            currentVersion: "1.0.0"
        )
        check(pickedNoChecksum?.checksumURL == nil, "updater: checksumURL is nil when .sha256 asset absent")
        check(
            selectAppUpdate(
                releases: [makeRelease("menubar-v1.0.0", asset: true)], tagPrefix: "menubar-v",
                assetName: "AucklandVPN.zip", currentVersion: "1.0.0"
            ) == nil,
            "updater: nil when current"
        )

        // MARK: - Escaping

        check(shellEscape("/a b/c") == "'/a b/c'", "shellEscape: spaces")
        check(shellEscape("o'clock") == "'o'\\''clock'", "shellEscape: quote")
        check(appleScriptEscape(#"a\b"c"#) == #"a\\b\"c"#, "appleScriptEscape")

        // MARK: - Shell pipe deadlock regression (>128 KB stdout)

        do {
            let res = try await run("/bin/sh", ["-c", "dd if=/dev/zero bs=1024 count=160 2>/dev/null | tr '\\0' 'A'"])
            check(
                res.exitCode == 0 && res.stdout.utf8.count == 160 * 1024,
                "shell: >128 KB stdout completes without pipe deadlock"
            )
        } catch {
            check(false, "shell: >128 KB stdout threw \(error)")
        }

        // MARK: - SHA-256 helper

        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AucklandVPN-selftest-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        } catch {
            check(false, "temp dir setup failed: \(error)")
            return
        }
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        do {
            let fileURL = tmpRoot.appendingPathComponent("hello.txt")
            try Data("hello\n".utf8).write(to: fileURL)
            let digest = try sha256Hex(of: fileURL)
            // Known SHA-256 of "hello\n"
            check(
                digest == "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03",
                "updater: sha256Hex matches known digest"
            )
        } catch {
            check(false, "updater: sha256Hex threw \(error)")
        }

        // MARK: - installBackboneScript

        let scriptTarget = tmpRoot.appendingPathComponent("bin/auckland-vpn").path
        let v1 = "#!/usr/bin/env bash\necho v1\n"
        let v2 = "#!/usr/bin/env bash\necho v2\n"
        do {
            // 1. Fresh install when target doesn't exist
            let installed = try await installBackboneScript(text: v1, to: scriptTarget)
            let attrs = try FileManager.default.attributesOfItem(atPath: scriptTarget)
            let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
            check(
                installed && FileManager.default.fileExists(atPath: scriptTarget) && (perms & 0o777) == 0o755,
                "installBackboneScript: fresh install creates executable 0755 script"
            )

            // 2. No-op when unchanged
            let unchanged = try await installBackboneScript(text: v1, to: scriptTarget)
            check(!unchanged, "installBackboneScript: no-op when content unchanged")

            // 3. Update succeeds even when stale .next exists
            let staleNext = scriptTarget + ".next"
            try "stale".write(toFile: staleNext, atomically: true, encoding: .utf8)
            let updated = try await installBackboneScript(text: v2, to: scriptTarget)
            let finalText = try String(contentsOfFile: scriptTarget, encoding: .utf8)
            check(
                updated && finalText == v2 && !FileManager.default.fileExists(atPath: staleNext),
                "installBackboneScript: updates cleanly with stale .next present"
            )

            // 4. Rejects invalid bash syntax without clobbering existing script
            do {
                _ = try await installBackboneScript(text: "#!/usr/bin/env bash\nif then fi\n", to: scriptTarget)
                check(false, "installBackboneScript: rejects invalid bash syntax")
            } catch {
                let stillV2 = (try? String(contentsOfFile: scriptTarget, encoding: .utf8)) == v2
                check(stillV2, "installBackboneScript: rejects invalid bash syntax and preserves existing")
            }
        } catch {
            check(false, "installBackboneScript: unexpected error \(error)")
        }

        // MARK: - Stage parsing

        do {
            _ = try parseStageOutput("STAGE_DIR=relative/path\n")
            check(false, "stage: rejects relative paths")
        } catch {
            check(true, "stage: rejects relative paths")
        }

        do {
            let stageDir = tmpRoot.appendingPathComponent("stage")
            try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
            let installScript = stageDir.appendingPathComponent("install.sh")
            let helperSrc = stageDir.appendingPathComponent("helper")
            let sudoersSrc = stageDir.appendingPathComponent("sudoers")
            try "#!/bin/sh\n".write(to: installScript, atomically: true, encoding: .utf8)
            try "#!/bin/sh\n".write(to: helperSrc, atomically: true, encoding: .utf8)
            try "user ALL=(root) NOPASSWD: /private/etc/auckland-vpn/helper\n".write(to: sudoersSrc, atomically: true, encoding: .utf8)

            let stageOut = """
            STAGE_DIR=\(stageDir.path)
            INSTALL_SCRIPT=\(installScript.path)
            HELPER_SRC=\(helperSrc.path)
            SUDOERS_SRC=\(sudoersSrc.path)
            HELPER_BIN=/private/etc/auckland-vpn/helper
            SUDOERS_FILE=/private/etc/sudoers.d/auckland-vpn
            LOG_FILE=/private/var/log/auckland-vpn/auckland-vpn.log
            EXTRA_UNKNOWN_KEY=ignored
            """
            let parsed = try parseStageOutput(stageOut)
            check(
                parsed.stageDir == stageDir.path
                    && parsed.installScript == installScript.path
                    && parsed.helperSrc == helperSrc.path
                    && parsed.sudoersSrc == sudoersSrc.path
                    && parsed.helperBin == "/private/etc/auckland-vpn/helper"
                    && parsed.sudoersFile == "/private/etc/sudoers.d/auckland-vpn"
                    && parsed.logFile == "/private/var/log/auckland-vpn/auckland-vpn.log",
                "stage: happy path with real temp files and optional LOG_FILE"
            )
        } catch {
            check(false, "stage: happy path threw \(error)")
        }
    }
}

let test = SelfTest()
await test.runTests()
print(test.failures == 0 ? "ALL TESTS PASSED" : "\(test.failures) FAILURES")
exit(test.failures == 0 ? 0 : 1)
