import SwiftUI

struct CourseSyncProgress:Identifiable {
    enum Phase:Int {case checking,downloading,indexing,completed,failed}
    let id:UUID
    let course:String
    var phase:Phase
    var detail:String?
    var failureStage:Phase?
    var upToDate=false
    var running:Bool{phase != .completed && phase != .failed}
}

struct CourseSyncPopup:View {
    @ObservedObject var model:ReaderModel
    @Environment(\.dismiss) private var dismiss
    @State private var progress:CourseSyncProgress
    let onRetry:()->Void
    init(model:ReaderModel,progress:CourseSyncProgress,onRetry:@escaping()->Void){self.model=model;_progress=State(initialValue:progress);self.onRetry=onRetry}
    var body:some View {
        let stage=progress.failureStage ?? progress.phase
        NavigationStack {
            VStack(alignment:.leading,spacing:22){
                Text(progress.course).font(.title3.weight(.semibold))
                ForEach(Array(["检查课程更新","下载 GitHub 仓库","建立目录与知识关联"].enumerated()),id:\.offset){index,title in
                    HStack(spacing:12){
                        if progress.running && stage.rawValue==index{ProgressView().frame(width:24)}
                        else{Image(systemName:progress.upToDate && index>0 ? "minus.circle":progress.phase == .failed && stage.rawValue==index ? "exclamationmark.circle.fill":progress.phase == .completed || stage.rawValue>index ? "checkmark.circle.fill":"circle").frame(width:24).foregroundStyle(progress.phase == .completed ? AppTheme.accentText : .secondary)}
                        Text(progress.upToDate && index==1 ? "无需下载":progress.upToDate && index==2 ? "沿用离线目录":title).foregroundStyle(progress.running && stage.rawValue==index ? .primary:.secondary)
                    }
                }
                if let detail=progress.detail{Text(detail).font(.callout).foregroundStyle(progress.phase == .failed ? AppTheme.dangerText : .secondary)}
                if progress.phase == .failed {
                    Button("重试") {
                        model.syncPresentation=nil
                        dismiss()
                        DispatchQueue.main.async(execute:onRetry)
                    }.buttonStyle(CompactPrimaryButtonStyle())
                }
                Button(progress.running ? "后台继续，返回阅读":"完成") {
                    if model.syncPresentation?.id==progress.id { model.syncPresentation=nil }
                    dismiss()
                }.buttonStyle(.bordered).frame(maxWidth:.infinity)
            }.padding(24)
            .navigationTitle(progress.phase == .completed ? "课程已就绪":progress.phase == .failed ? "同步未完成":"正在更新课程")
            .navigationBarTitleDisplayMode(.inline)
        }.presentationDetents([.height(370)]).interactiveDismissDisabled(progress.running)
        .onReceive(model.$syncPresentation){if let update=$0,update.id==progress.id{progress=update}}
        .onDisappear{if model.syncPresentation?.id==progress.id{model.syncPresentation=nil}}
    }
}
