import SwiftUI

struct AgentToolCallCard:View {
    let step:AgentStep
    @State private var expanded=false
    var body:some View {
        DisclosureGroup(isExpanded:$expanded){
            VStack(alignment:.leading,spacing:10){
                if !step.arguments.isEmpty {
                    Text("参数").font(.caption.weight(.semibold))
                    Text(String(decoding:(try? JSONSerialization.data(withJSONObject:step.arguments,options:[.prettyPrinted,.sortedKeys])) ?? Data(),as:UTF8.self)).font(.caption.monospaced()).textSelection(.enabled)
                }
                Text("结果").font(.caption.weight(.semibold))
                Text(step.detail).font(.caption).textSelection(.enabled)
                ShareLink(item:step.detail){Label("分享结果",systemImage:"square.and.arrow.up").font(.caption)}
            }.padding(.top,8)
        } label: {
            HStack(spacing:8){
                Image(systemName:step.kind == .error ? "exclamationmark.triangle":step.kind == .denied ? "hand.raised":"checkmark.circle").foregroundStyle(step.kind == .error ? .red:step.kind == .denied ? .orange:.green)
                VStack(alignment:.leading,spacing:3){
                    Text(step.title).font(.caption.weight(.semibold))
                    Text(step.summary ?? "查看详情").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:14,style:.continuous))
    }
}
