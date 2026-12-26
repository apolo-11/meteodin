import SwiftUI

struct PrivacyPolicyView: View {
    private let paragraphs: [String]

    init() {
        let url = Bundle.main.url(forResource: "PrivacyPolicy", withExtension: "md")
        let policy = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        paragraphs = policy.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\n\n")
            .filter { !$0.isEmpty && !$0.hasPrefix("# ") }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if paragraphs.isEmpty {
                    Text("Zásady ochrany soukromí nejsou dostupné.")
                }
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    if paragraph.hasPrefix("## ") {
                        Text(paragraph.dropFirst(3))
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                    } else {
                        let formatted = try? AttributedString(markdown: paragraph, options: .init(interpretedSyntax: .inlineOnly))
                        Text(formatted ?? AttributedString(paragraph))
                            .textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: 600, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Zásady ochrany soukromí")
        .navigationBarTitleDisplayMode(.inline)
    }
}
