import SwiftUI

/// What to ask, by moment. Lives on the everyday iPhone, so the face never has to teach.
struct ThingsToSay: View {
    private struct Idea { let text: String; var needs: String? }
    private let groups: [(String, [Idea])] = [
        ("Cooking", [.init(text: "Set a pasta timer for nine minutes"), .init(text: "No, make it eleven"), .init(text: "How many grams is a cup of flour?", needs: "Claude key")]),
        ("Morning", [.init(text: "Wake me on weekdays at 6:30"), .init(text: "Good morning"), .init(text: "What's on my calendar tomorrow?", needs: "Calendar access")]),
        ("Shopping", [.init(text: "Add milk and eggs to my shopping list"), .init(text: "Undo that"), .init(text: "Find a hardware store near me")]),
        ("Out the door", [.init(text: "Do I need an umbrella today?"), .init(text: "Remind me to call Aino tomorrow at nine", needs: "Reminders access"), .init(text: "Send me that", needs: "Paired iPhone")]),
        ("Any time", [.init(text: "Remind me to water the plants every Friday", needs: "Reminders access"), .init(text: "Remember that I'm allergic to nuts"), .init(text: "Run the good night shortcut", needs: "A shortcut you made")])
    ]

    var body: some View {
        List {
            Section {} footer: { Text("Start with “Hey Mac” at the desk. After an answer, just keep talking. “Thanks” ends it.").font(.subheadline).foregroundStyle(Color.quiet) }
            ForEach(groups, id: \.0) { name, ideas in
                Section(name) {
                    ForEach(ideas, id: \.text) { idea in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("“\(idea.text)”")
                            if let needs = idea.needs { Text("Needs: \(needs)").font(.footnote).foregroundStyle(Color.quiet) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .navigationTitle("Things to say").navigationBarTitleDisplayMode(.inline)
    }
}
