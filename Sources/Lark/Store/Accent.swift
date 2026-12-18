import SwiftUI

enum Accent {
    static let all: [(name: String, color: Color)] = [
        ("Gold", Color(red: 0.84, green: 0.69, blue: 0.42)),     // champagne gold
        ("Iris", Color(red: 0.58, green: 0.56, blue: 0.98)),     // soft periwinkle
        ("Lagoon", Color(red: 0.30, green: 0.74, blue: 0.76)),   // clear teal
        ("Sakura", Color(red: 0.94, green: 0.57, blue: 0.69)),   // cherry-blossom pink
        ("Fern", Color(red: 0.46, green: 0.77, blue: 0.54)),     // fresh green
        ("Ember", Color(red: 0.96, green: 0.56, blue: 0.38)),    // warm coral
        ("Moon", Color(red: 0.76, green: 0.78, blue: 0.84)),     // silver
    ]

    static func color(_ name: String) -> Color {
        all.first { $0.name == name }?.color ?? all[0].color
    }
}
