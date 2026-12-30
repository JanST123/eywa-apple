import SwiftUI

struct CreatePollSheet: View {
    let onCreate: (_ question: String, _ answers: [String], _ isDisclosed: Bool) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var question: String = ""
    @State private var answers: [String] = ["", ""]
    @State private var isDisclosed: Bool = true

    private var cleanedAnswers: [String] {
        answers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private var canCreate: Bool {
        !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && cleanedAnswers.count >= 2
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Frage") {
                    TextField("z. B. Was sollen wir heute spielen?", text: $question)
                }

                Section("Antwortmöglichkeiten") {
                    ForEach(answers.indices, id: \.self) { index in
                        HStack {
                            TextField("Option \(index + 1)", text: $answers[index])
                            if answers.count > 2 {
                                Button(role: .destructive) {
                                    answers.remove(at: index)
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if answers.count < 8 {
                        Button {
                            answers.append("")
                        } label: {
                            Label("Option hinzufügen", systemImage: "plus.circle")
                        }
                    }
                }

                Section {
                    Toggle("Ergebnisse sofort anzeigen", isOn: $isDisclosed)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Neue Umfrage")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Erstellen") {
                        onCreate(
                            question.trimmingCharacters(in: .whitespacesAndNewlines),
                            cleanedAnswers,
                            isDisclosed
                        )
                        dismiss()
                    }
                    .disabled(!canCreate)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }
}
