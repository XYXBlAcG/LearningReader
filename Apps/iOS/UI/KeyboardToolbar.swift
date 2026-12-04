import SwiftUI
import UIKit

extension View {
    func dismissKeyboardToolbar() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.title3)
                        .frame(width: 44, height: 36)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("收起键盘")
                .padding(.trailing, 16)
                .padding(.bottom, 6)
            }
        }
    }
}
