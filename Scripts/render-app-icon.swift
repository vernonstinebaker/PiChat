// Renders PiChat app icon: 1024px master, then scales to all sizes.
// Usage:  swift Scripts/render-app-icon.swift
// Output: /tmp/pichat-icon/

import SwiftUI
import AppKit

struct IconView: View {
    var body: some View {
        ZStack {
            backdrop
            glyph
        }
        .frame(width: 1024, height: 1024)
    }

    private var backdrop: some View {
        ZStack {
            // Rich vibrant gradient — deep purple → bright cyan-teal
            LinearGradient(
                colors: [
                    Color(red: 0.38, green: 0.14, blue: 0.60),
                    Color(red: 0.16, green: 0.32, blue: 0.62),
                    Color(red: 0.05, green: 0.48, blue: 0.56)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Primary glass highlight — top-left light source
            RadialGradient(
                colors: [
                    Color.white.opacity(0.45),
                    Color.white.opacity(0.08),
                    Color.white.opacity(0.0)
                ],
                center: UnitPoint(x: 0.22, y: 0.12),
                startRadius: 0,
                endRadius: 720
            )
            .blendMode(.plusLighter)

            // Secondary highlight — bottom-right bounce light
            RadialGradient(
                colors: [
                    Color(red: 0.10, green: 0.80, blue: 0.90).opacity(0.55),
                    Color.clear
                ],
                center: UnitPoint(x: 0.70, y: 1.05),
                startRadius: 0,
                endRadius: 780
            )
            .blendMode(.plusLighter)

            // Subtle center glow for depth
            RadialGradient(
                colors: [
                    Color(red: 0.30, green: 0.10, blue: 0.50).opacity(0.50),
                    Color.clear
                ],
                center: UnitPoint(x: 0.5, y: 0.5),
                startRadius: 0,
                endRadius: 500
            )
            .blendMode(.plusLighter)
        }
    }

    private var glyph: some View {
        ZStack {
            Text("π")
                .font(.system(size: 600, weight: .heavy, design: .default))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color.white, Color(white: 0.85)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .shadow(color: .black.opacity(0.55), radius: 26, y: 22)
                .shadow(color: .black.opacity(0.30), radius: 6, y: 4)
                .position(x: 340, y: 460)

            HStack(spacing: 16) {
                Circle().fill(.white.opacity(0.98))
                    .shadow(color: .black.opacity(0.50), radius: 12, y: 8)
                    .frame(width: 52, height: 52)
                Circle().fill(.white.opacity(0.72))
                    .shadow(color: .black.opacity(0.40), radius: 10, y: 6)
                    .frame(width: 52, height: 52)
                Circle().fill(.white.opacity(0.46))
                    .shadow(color: .black.opacity(0.30), radius: 8, y: 5)
                    .frame(width: 52, height: 52)
            }
            .position(x: 795, y: 663)
        }
    }
}

@MainActor
func render(size: Int, path: String) throws {
    let view = IconView()
    let renderer = ImageRenderer(content: view)
    renderer.scale = 1.0
    renderer.proposedSize = ProposedViewSize(width: CGFloat(size), height: CGFloat(size))
    guard let cgImage = renderer.cgImage else {
        throw NSError(domain: "icon", code: 1)
    }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    rep.size = NSSize(width: size, height: size)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "icon", code: 2)
    }
    try data.write(to: URL(fileURLWithPath: path))
}

// Render 1024 master only — then scale with sips
let masterPath = "/tmp/pichat-icon/master_1024.png"
let masterSize = 1024
MainActor.assumeIsolated {
    do {
        try render(size: masterSize, path: masterPath)
        print("rendered 1024 master → \(masterPath)")
    } catch {
        print("ERROR: \(error)")
        exit(1)
    }
}

// Scale to all required sizes
let sizes: [(name: String, size: Int)] = [
    ("icon_16x16", 16),
    ("icon_16x16@2x", 32),
    ("icon_32x32", 32),
    ("icon_32x32@2x", 64),
    ("icon_128x128", 128),
    ("icon_128x128@2x", 256),
    ("icon_256x256", 256),
    ("icon_256x256@2x", 512),
    ("icon_512x512", 512),
    ("icon_512x512@2x", 1024),
]

@discardableResult
func run(_ args: String...) -> Int32 {
    let proc = Process()
    proc.launchPath = "/usr/bin/env"
    proc.arguments = args
    proc.launch()
    proc.waitUntilExit()
    return proc.terminationStatus
}

for (name, sz) in sizes {
    let out = "/tmp/pichat-icon/\(name).png"
    let result = run("sips", "-z", "\(sz)", "\(sz)", masterPath, "--out", out)
    if result != 0 {
        print("ERROR scaling to \(sz): exit code \(result)")
        exit(1)
    }
    print("  scaled \(sz)→ \(out)")
}
