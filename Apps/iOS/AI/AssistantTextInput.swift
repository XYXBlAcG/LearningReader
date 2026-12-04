import SwiftUI

struct AssistantTextInput: View {
    let title: String
    @Binding var text: String
    var lines = 1...5
    var capsule = false

    var body: some View {
        let field = TextField(title, text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .lineLimit(lines)
            .padding(.horizontal, 15)
            .padding(.vertical, 11)
            .frame(minHeight: 46)
        if #available(iOS 27.0, *) {
            field.background(.regularMaterial, in: capsule ? TextInputBorderShape.capsule : .roundedRectangle)
        } else {
            field.background(.regularMaterial, in: RoundedRectangle(cornerRadius: capsule ? 23 : 14))
        }
    }
}
