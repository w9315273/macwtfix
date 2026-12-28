import SwiftUI
import AppKit
import ServiceManagement

// 在 SwiftUI 分发前处理辅助按键, 确保未开启全局功能时仍能录入.
final class SettingsWindow: NSWindow {
    weak var model: Model?

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown where event.keyCode == GestureEscape.key:
            if model?.engine.cancelGesture() == true { return }
        case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
            if model?.handleLocal(event) == true { return }
        default: break
        }
        super.sendEvent(event)
    }

}

private let blue = Color(nsColor: .systemBlue)
private let panelBorder = Color.primary.opacity(0.10)

private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct SymbolTile: View {
    let icon: String
    let tint: Color
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 25, height: 25)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }
}

private struct Sidebar: View {
    @ObservedObject var model: Model

    private func entry(_ panel: Panel) -> some View {
        let selected = model.panel == panel
        return Button {
            model.panel = panel
        } label: {
            HStack(spacing: 10) {
                SymbolTile(icon: panel.icon, tint: panel.tint)
                Text(panel.rawValue).font(.system(size: 14, weight: selected ? .semibold : .regular))
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 39)
            .background(selected ? Color.primary.opacity(0.095) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func group(_ name: String) -> some View {
        Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            .padding(.leading, 11).padding(.top, 21).padding(.bottom, 4)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 42, height: 42)
                Text("MacWTFix").font(.system(size: 18, weight: .bold))
            }
            .padding(.leading, 3).padding(.bottom, 18)
            entry(.general)
            group("鼠标")
            entry(.buttons)
            entry(.scroll)
            group("系统")
            entry(.dock)
            Spacer()
            entry(.about)
            Divider().padding(.vertical, 10)
            HStack(spacing: 8) {
                Circle().fill(model.running && model.conflicts.isEmpty ? Color.green :
                              model.enabled && !model.modules.isEmpty ? .orange : .secondary)
                    .frame(width: 8, height: 8)
                Text(model.status).font(.callout).foregroundStyle(.secondary)
            }.padding(.leading, 13).padding(.bottom, 3)
        }
        .padding(.top, 48).padding(.bottom, 20).padding(.horizontal, 12)
        .frame(width: 192)
        .background(SidebarMaterial())
    }
}

struct MainView: View {
    static let size = CGSize(width: 816, height: 560)
    @ObservedObject var model: Model

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model)
            Divider()
            VStack(alignment: .leading, spacing: 21) {
                HStack(spacing: 12) {
                    Text(model.panel.rawValue).font(.system(size: 22, weight: .bold))
                    Spacer()
                    if !model.panel.module.isEmpty {
                        if model.enabled && model.modules.contains(model.panel.module) &&
                            !model.activeModules.contains(model.panel.module) {
                            Button(model.authorized ? "返回通用" : "查看授权") { model.panel = .general }
                                .buttonStyle(.link).font(.callout)
                        } else if !model.enabled {
                            Button("总开关已关闭") { model.panel = .general }.buttonStyle(.link).font(.callout)
                        }
                        Toggle("启用" + model.panel.rawValue, isOn: model.moduleBinding(model.panel.module))
                            .labelsHidden().toggleStyle(.switch)
                    }
                }
                .frame(height: 32)
                Group {
                    switch model.panel {
                    case .general: GeneralView(model: model)
                    case .buttons: ButtonsView(model: model)
                    case .scroll: ScrollViewSettings(model: model)
                    case .dock: DockView()
                    case .about: AboutView(model: model)
                    }
                }.frame(maxWidth: .infinity, alignment: .topLeading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 29).padding(.top, 34).padding(.bottom, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .coordinateSpace(name: "settingsContent")
        .ignoresSafeArea()
        .alert("MacWTFix", isPresented: Binding(get: { model.message != nil },
                                                 set: { if !$0 { model.message = nil } })) {
            Button("好") { model.message = nil }
        } message: { Text(model.message ?? "") }
    }
}

private struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.78), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(panelBorder))
    }
}

private struct SettingRow<Control: View>: View {
    let title: String
    let icon: String
    let color: Color
    @ViewBuilder let control: Control
    init(_ title: String, _ icon: String, _ color: Color = blue, @ViewBuilder control: () -> Control) {
        self.title = title
        self.icon = icon
        self.color = color
        self.control = control()
    }
    var body: some View {
        HStack(spacing: 11) {
            SymbolTile(icon: icon, tint: color)
            Text(title)
            Spacer()
            control
        }
        .frame(height: 46).padding(.horizontal, 16)
    }
}

private struct GeneralView: View {
    @ObservedObject var model: Model
    private var hint: String {
        if !model.enabled { return "已暂停全部功能, 各项设置仍会保留" }
        if model.modules.isEmpty { return "在下方选择要启用的功能" }
        if !model.authorized { return "需要辅助功能权限才能全局处理鼠标操作" }
        if !model.conflicts.isEmpty { return "旧应用退出后, 对应功能将自动启用" }
        return "已启用 \(model.activeModules.rawValue.nonzeroBitCount) 项功能, 关闭窗口后继续运行"
    }

    private func feature(_ panel: Panel, _ description: String) -> some View {
        HStack(spacing: 10) {
            Button {
                model.panel = panel
            } label: {
                HStack(spacing: 11) {
                    SymbolTile(icon: panel.icon, tint: panel.tint)
                    Text(panel.rawValue).frame(width: 55, alignment: .leading)
                    Text(description).font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 3)
                }
                .frame(height: 49).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("查看" + panel.rawValue + "设置")
            Toggle("启用" + panel.rawValue, isOn: model.moduleBinding(panel.module))
                .labelsHidden().toggleStyle(.switch)
            Button { model.panel = panel } label: {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary).frame(width: 14, height: 34).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("打开" + panel.rawValue)
        }
        .padding(.horizontal, 16)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Card {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("启用 MacWTFix").font(.system(size: 16, weight: .semibold))
                        Text(hint).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("启用 MacWTFix", isOn: Binding(get: { model.enabled },
                        set: { if $0 { model.enable() } else { model.pause() } }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.large)
                }
                .padding(.horizontal, 15).frame(height: 77)
                Divider().padding(.leading, 16)
                SettingRow("辅助功能", "accessibility", .indigo) {
                    if model.authorized {
                        Label("已授权", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Text("未授权").foregroundStyle(.secondary)
                        Button("前往授权...") { model.requestAccess() }.buttonStyle(.borderedProminent)
                    }
                }
                if !model.conflicts.isEmpty && model.enabled {
                    Divider().padding(.leading, 52)
                    SettingRow(model.conflictNames + " 正在运行", "arrow.triangle.2.circlepath", .orange) {
                        if model.authorized {
                            Button("退出旧版并接管") { model.takeOver() }.buttonStyle(.borderedProminent)
                        } else {
                            Text("暂由旧版处理").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Text("功能").font(.headline).padding(.leading, 3).padding(.top, 3).padding(.bottom, -6)
            Card {
                feature(.buttons, "点按 / 按住 / 四向拖动")
                Divider().padding(.leading, 52)
                feature(.scroll, "方向 / 平滑 / 修饰键")
                Divider().padding(.leading, 52)
                feature(.dock, "单击图标逐个收起或恢复窗口")
            }
            Card {
                SettingRow("在菜单栏中显示", "menubar.rectangle", .gray) {
                    Toggle("在菜单栏中显示", isOn: $model.menuVisible).labelsHidden().toggleStyle(.switch)
                }
                Divider().padding(.leading, 52)
                SettingRow("登录时自动启动", "power", .teal) {
                    if model.approvalNeeded {
                        Button("允许登录项...") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    Toggle("登录时自动启动", isOn: Binding(get: { model.login }, set: model.setLogin))
                        .labelsHidden().toggleStyle(.switch)
                }
            }
        }
    }
}

private struct DockView: View {
    private let counts = [2, 1, 0, 1, 2]
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Card {
                VStack(alignment: .leading, spacing: 7) {
                    Text("单击当前应用的图标").font(.system(size: 15, weight: .semibold))
                    Text("每次收起一个窗口, 全部收起后再逐个恢复")
                        .foregroundStyle(.secondary)
                    HStack(spacing: 0) {
                        ForEach(counts.indices, id: \.self) { index in
                            if index > 0 {
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                                    .font(.system(size: 11, weight: .semibold))
                                Spacer(minLength: 4)
                            }
                            VStack(spacing: 9) {
                                WindowPreview(count: counts[index])
                                Text(["2 个窗口", "1 个窗口", "全部收起", "1 个窗口", "全部恢复"][index])
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }.padding(.top, 16)
                }
                .padding(20)
            }
            Text("单击规则").font(.headline).padding(.leading, 3).padding(.top, 5).padding(.bottom, -8)
            Card {
                SettingRow("其他应用", "arrow.left.arrow.right", .indigo) {
                    Text("照常启动或切换到该应用").foregroundStyle(.secondary)
                }
                Divider().padding(.leading, 52)
                SettingRow("多个应用", "square.stack.3d.up.fill", .teal) {
                    Text("分别记住各自的收起和恢复顺序").foregroundStyle(.secondary)
                }
                Divider().padding(.leading, 52)
                SettingRow("右键 / 拖动 / 长按", "hand.point.up.left.fill", .orange) {
                    Text("保留系统行为").foregroundStyle(.secondary)
                }
            }
            Text("全屏窗口和对话框不参与收起. 系统已恢复一个窗口时, 同一次单击不会再恢复第二个.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .lineSpacing(3).padding(.horizontal, 3)
        }
    }
}

private struct WindowPreview: View {
    let count: Int
    private func pane(_ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(tint.opacity(0.65)).frame(width: 3, height: 3) }
            }
            RoundedRectangle(cornerRadius: 2).fill(tint.opacity(0.17))
        }
        .padding(4).frame(width: 43, height: 32)
        .background(.white, in: RoundedRectangle(cornerRadius: 5))
        .shadow(color: .black.opacity(0.14), radius: 3, y: 2)
    }
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: [.indigo.opacity(0.32), .blue.opacity(0.18), .teal.opacity(0.24)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            if count == 2 { pane(.indigo).offset(x: -8, y: -11) }
            if count > 0 { pane(.blue).offset(x: count == 2 ? 8 : 0, y: count == 2 ? -1 : -6) }
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { item in
                    RoundedRectangle(cornerRadius: 2).fill([Color.teal, .indigo, .orange][item].gradient)
                        .frame(width: 8, height: 8)
                }
                ForEach(0..<(2 - count), id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 9, height: 6)
                }
            }
            .padding(3).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5)).offset(y: 28)
        }.frame(width: 79, height: 80).accessibilityHidden(true)
    }
}

private struct ScrollViewSettings: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Card {
                SettingRow("反转鼠标滚动方向", "arrow.up.arrow.down") {
                    Toggle("反转方向", isOn: $model.preferences.reverse).labelsHidden().toggleStyle(.switch)
                }
                Divider().padding(.leading, 52)
                SettingRow("平滑滚动", "waveform.path", .indigo) {
                    Picker("平滑滚动", selection: $model.preferences.smooth) {
                        ForEach(Smoothness.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 195)
                        .help("常规适合逐行阅读, 停轮后较快收住. 柔和的每格距离更长, 快速连滚时惯性更明显")
                }
                Divider().padding(.leading, 52)
                SettingRow("滚动速度", "speedometer", .teal) {
                    Picker("滚动速度", selection: $model.preferences.speed) {
                        ForEach(Speed.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 195)
                }
                Divider().padding(.leading, 52)
                SettingRow("低速时自动精准滚动", "scope", .orange) {
                    Toggle("低速时自动精准滚动", isOn: $model.preferences.slowPrecision).labelsHidden().toggleStyle(.switch)
                }
            }
            HStack {
                Text("键盘修饰键").font(.headline)
                Spacer()
                Button("恢复默认按键") { model.preferences.modifiers = Preferences().modifiers }
                    .buttonStyle(.link).font(.callout)
            }.padding(.horizontal, 3).padding(.top, 5)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 10) {
                ForEach(WheelMode.allCases, id: \.self) { mode in
                    Card {
                        HStack(spacing: 7) {
                            Image(systemName: mode.symbol).foregroundStyle(blue).frame(width: 20)
                            Text(mode.rawValue)
                            Spacer(minLength: 0)
                            Picker(mode.rawValue, selection: Binding(
                                get: { model.preferences.modifiers[mode] ?? [] },
                                set: { model.preferences.setModifier($0, for: mode) })) {
                                Text("无").tag(Modifiers())
                                Divider()
                                ForEach(Modifiers.choices, id: \.self) { Text($0.symbols).tag($0) }
                            }.labelsHidden().frame(width: 91).font(.system(size: 15))
                        }.padding(.horizontal, 13).frame(height: 56)
                    }
                }
            }
            Text("选择已占用的组合键会交换绑定. 触控板, 惯性滚动和原生横滚保持原样")
                .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 3)
        }
    }
}

private struct AboutView: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 98, height: 98)
            Text("MacWTFix").font(.system(size: 24, weight: .bold))
            Text("版本 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "未知")  /  本地试用版")
                .foregroundStyle(.secondary)
            Card {
                SettingRow("完全离线", "network.slash", .teal) {
                    Text("无联网请求, 无更新检查").foregroundStyle(.secondary)
                }
                Divider().padding(.leading, 52)
                SettingRow("本地偏好设置", "internaldrive") {
                    Text("所有鼠标共用一份配置").foregroundStyle(.secondary)
                }
                Divider().padding(.leading, 52)
                SettingRow("输入处理", "lock.fill", .indigo) {
                    Text("不保存操作历史").foregroundStyle(.secondary)
                }
            }.padding(.vertical, 8)
            HStack(spacing: 12) {
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                Button("退出 MacWTFix") { NSApp.terminate(nil) }
            }
            if !model.imported.isEmpty {
                Text("已从 " + model.imported.joined(separator: " / ") + " 导入偏好设置")
                    .foregroundStyle(.secondary).font(.callout)
            }
            Text("关闭窗口后继续运行, 完全退出后停止处理")
                .foregroundStyle(.secondary).font(.callout)
        }
    }
}

private extension GestureKind {
    var symbol: String {
        switch self {
        case .click: return "computermouse"
        case .hold: return "timer"
        case .dragUp: return "arrow.up"
        case .dragDown: return "arrow.down"
        case .dragLeft: return "arrow.left"
        case .dragRight: return "arrow.right"
        }
    }
}

private struct ButtonsView: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(spacing: 13) {
            VStack(spacing: 4) {
                Image(systemName: model.capturePending?.kind.symbol ?? (model.captureFeedback == nil ? "plus" : "checkmark.circle"))
                    .font(.system(size: 23, weight: .medium)).foregroundStyle(blue)
                    .frame(height: 26)
                Text(model.capturePending.map { "按键 \($0.number) / \($0.kind.rawValue)" }
                     ?? model.captureFeedback ?? "在这里点按或按住鼠标侧键和中键")
                    .font(.system(size: 13, weight: .medium))
                Text("支持四向拖动, 松开确认, 按 Esc 取消")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity).frame(height: 88)
            .background(blue.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(blue.opacity(0.45),
                style: StrokeStyle(lineWidth: 1.3, dash: [5, 4])))
            .background(CaptureSurface(model: model))
            .help("横向或纵向移动至少 \(Int(ButtonMotion.minimumDistance)) 个屏幕点. 松开时以位移更大的方向为准")
            Card {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(model.preferences.buttons, id: \.id) { row in
                                if model.preferences.buttons.first(where: { $0.number == row.number })?.id == row.id {
                                    HStack {
                                        Text("按键 \(row.number)").font(.system(size: 12, weight: .semibold))
                                        if row.number == 3 { Text("中键").font(.callout).foregroundStyle(.secondary) }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 15).frame(height: 29)
                                    .background(Color.secondary.opacity(0.085))
                                }
                                HStack(spacing: 10) {
                                    Button {
                                        model.preferences.buttons.removeAll { $0.id == row.id }
                                    } label: {
                                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary).font(.system(size: 16))
                                    }
                                    .buttonStyle(.plain).help("移除绑定")
                                    .accessibilityLabel("移除按键 \(row.number) 的\(row.kind.rawValue)绑定")
                                    if row.kind.isDrag {
                                        Image(systemName: row.kind.symbol)
                                            .foregroundStyle(blue).accessibilityHidden(true)
                                    }
                                    Text(row.kind.rawValue)
                                    Spacer()
                                    actionMenu(row)
                                }
                                .padding(.horizontal, 15).frame(height: 44)
                                .background(model.focusedBinding == row.id ? blue.opacity(0.12) : .clear)
                                .id(row.id)
                                Divider()
                            }
                            if model.preferences.buttons.isEmpty {
                                Text("尚未添加按键").foregroundStyle(.secondary).padding(.vertical, 95)
                            }
                        }
                    }
                    .onChange(of: model.focusedBinding) { _, value in
                        if let value { withAnimation { proxy.scrollTo(value, anchor: .center) } }
                    }
                }
            }
            .frame(height: 282)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            HStack(spacing: 10) {
                Text("按住时长")
                Slider(value: $model.preferences.holdMilliseconds, in: Preferences.holdRange, step: Preferences.holdStep)
                    .accessibilityLabel("按住时长")
                    .accessibilityValue("\(Int(model.preferences.holdMilliseconds)) 毫秒")
                    .help("录入和触发长按都使用这个时长. 绑定拖动后, 松开时才执行长按")
                Text("\(Int(model.preferences.holdMilliseconds)) ms")
                    .monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 64, alignment: .trailing)
                Button("恢复默认值...") { model.resetButtons = true }
                    .padding(.leading, 14)
            }.padding(.horizontal, 3)
        }
        .alert("恢复默认按键?", isPresented: $model.resetButtons) {
            Button("取消", role: .cancel) {}
            Button("恢复默认值", role: .destructive) {
                model.preferences.buttons = Preferences().buttons
                model.preferences.holdTime = Preferences().holdTime
            }
        } message: {
            Text("将恢复默认按键绑定和按住时长. 滚动设置保持不变")
        }
        .sheet(item: $model.recording) { row in ShortcutEditor(model: model, row: row) }
    }

    func actionMenu(_ row: ButtonBinding) -> some View {
        Menu {
            ForEach(Action.options, id: \.self) { action in
                Button {
                    model.setAction(action, for: row.id)
                } label: {
                    if action == row.action { Label(action.title, systemImage: "checkmark") }
                    else { Text(action.title) }
                }
            }
            Divider()
            Button("录制键盘快捷键...") {
                model.proposed = nil
                model.recording = row
            }
        } label: { Text(row.action.title) }
        .frame(width: 210)
        .accessibilityLabel("按键 \(row.number) \(row.kind.rawValue): \(row.action.title)")
    }
}

private struct ShortcutEditor: View {
    @ObservedObject var model: Model
    let row: ButtonBinding
    var body: some View {
        VStack(spacing: 16) {
            Text("按键 \(row.number) / \(row.kind.rawValue)").font(.headline)
            Text(model.proposed?.label ?? "请按下快捷键")
                .font(.system(size: 21, weight: .medium))
                .frame(maxWidth: .infinity).frame(height: 68)
                .background(blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 11))
                .overlay(KeyCapture(model: model))
            Text("重新按键可替换, 按 Esc 取消").foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消") { model.recording = nil }
                Button("保存") {
                    if let shortcut = model.proposed { model.setAction(.shortcut(shortcut), for: row.id) }
                    model.recording = nil
                }.disabled(model.proposed == nil).buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 350)
        .onDisappear { model.proposed = nil }
    }
}

// 只在本应用的录制面板中接收键盘事件, 不监听其他应用.
private struct KeyCapture: NSViewRepresentable {
    let model: Model
    func makeNSView(context: Context) -> RecorderView {
        let recorder = RecorderView()
        recorder.model = model
        return recorder
    }
    func updateNSView(_ nsView: RecorderView, context: Context) {}
    static func dismantleNSView(_ nsView: RecorderView, coordinator: ()) { nsView.stop() }
}

private final class RecorderView: NSView {
    weak var model: Model?
    private var monitor: Any?
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let model = self.model, let window = self.window, window.isKeyWindow,
                  e.window === window, model.recording != nil else { return e }
            if e.keyCode == 53 { model.recording = nil; return nil }
            if e.isARepeat { return nil }
            let special: [UInt16: String] = [
                36: "↩", 48: "⇥", 49: "空格", 51: "⌫", 76: "⌤", 115: "↖", 116: "⇞", 117: "⌦",
                119: "↘", 121: "⇟", 123: "←", 124: "→", 125: "↓", 126: "↑",
                122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7",
                100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
            ]
            let modifiers = Modifiers(flags: CGEventFlags(rawValue: UInt64(e.modifierFlags.rawValue)))
            let name = special[e.keyCode] ?? e.characters(byApplyingModifiers: [])?.uppercased() ?? ""
            model.proposed = Shortcut(e.keyCode, modifiers, name.isEmpty ? "键 \(e.keyCode)" : name)
            return nil
        }
    }
}

// 以可见录入区的实际位置为准, 避免持有临时视图的引用.
private struct CaptureSurface: View {
    let model: Model
    var body: some View {
        GeometryReader { geometry in
            let rectangle = geometry.frame(in: .named("settingsContent"))
            Color.clear
                .onAppear { model.captureFrame = rectangle }
                .onChange(of: rectangle) { _, value in model.captureFrame = value }
                .onDisappear { model.captureFrame = .null }
        }.allowsHitTesting(false)
    }
}
