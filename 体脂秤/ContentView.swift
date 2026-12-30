import SwiftUI
import UIKit
import Foundation
@preconcurrency import CoreBluetooth
import Combine
import HealthKit

@main struct AntAfouScaleApp: App {
    @StateObject private var scale = ScaleManager()
    @StateObject private var profile = UserProfile()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(scale)
                .environmentObject(profile)
        }
    }
}

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var scale: ScaleManager
    @EnvironmentObject private var profile: UserProfile
    @State private var tab = 0
    @AppStorage("afu.hasPairedScale") private var hasPairedScale = false
    @AppStorage("afu.family.hasPromptedInitial") private var hasPromptedInitial = false
    @State private var showingMemberSheet = false
    @State private var showingInitialPrompt = false
    @State private var showingUnknownMember = false
    @State private var suggestedWeight: Double?

    var body: some View {
        Group {
            if hasPairedScale {
                TabView(selection: $tab) {
                    DashboardView().tabItem { Label("测量", systemImage: "waveform.path.ecg") }.tag(0)
                    HistoryView().tabItem { Label("历史", systemImage: "chart.line.uptrend.xyaxis") }.tag(1)
                    ProfileView().tabItem { Label("我的", systemImage: "person.crop.circle") }.tag(2)
                }
            } else {
                PairingView()
            }
        }
        .tint(.teal)
        .onAppear { scale.profile = profile }
        .onChange(of: scenePhase) { phase in if phase == .active { scale.startScan() } }
        .onAppear { promptForInitialMemberIfNeeded() }
        .onChange(of: hasPairedScale) { _ in promptForInitialMemberIfNeeded() }
        .onChange(of: scale.unrecognizedWeight) { weight in
            guard let weight else { return }
            suggestedWeight = weight
            showingUnknownMember = true
        }
        .alert("添加家庭成员", isPresented: $showingInitialPrompt) {
            Button("暂不添加", role: .cancel) { hasPromptedInitial = true }
            Button("添加成员") { hasPromptedInitial = true; suggestedWeight = nil; showingMemberSheet = true }
        } message: {
            Text("首次使用时添加家庭成员，之后体脂秤会自动识别并归属测量记录。")
        }
        .alert("同步到 Apple 健康？", isPresented: Binding(
            get: { scale.pendingSyncPrompt != nil },
            set: { if !$0 { scale.dismissPendingSync() } })) {
            Button("不同步", role: .cancel) { scale.dismissPendingSync() }
            Button("同步") { scale.confirmPendingSync() }
        } message: {
            if let m = scale.pendingSyncPrompt {
                Text("本次测量 \(m.weight, specifier: "%.1f") kg，体脂率 \(m.bodyFat, specifier: "%.1f")%，是否同步到 Apple 健康？")
            }
        }
        .alert("可能是新成员", isPresented: $showingUnknownMember) {
            Button("暂不添加", role: .cancel) { scale.clearUnrecognizedWeight() }
            Button("添加成员") { showingMemberSheet = true }
        } message: {
            Text("检测到 \(suggestedWeight ?? 0, specifier: "%.2f") kg 的体重与现有成员差异较大，是否添加新成员？")
        }
        .sheet(isPresented: $showingMemberSheet) {
            AddFamilyMemberView(referenceWeight: suggestedWeight) { member in
                profile.addMember(member)
                scale.assignUnrecognizedMeasurement(to: member)
                scale.clearUnrecognizedWeight()
                hasPromptedInitial = true
            }
        }
    }

    private func promptForInitialMemberIfNeeded() {
        if hasPairedScale && !hasPromptedInitial { showingInitialPrompt = true }
    }
}

struct DashboardView: View {
    @EnvironmentObject private var scale: ScaleManager
    @EnvironmentObject private var profile: UserProfile

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                weightCard
                
                if let measurement = scale.currentMeasurement {
                    metricGrid(measurement)
                } else {
                    measuringHint
                }
                Spacer()
            }
            .padding()
            .onAppear {
                scale.startScan()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { scale.startScan(manual: true) } label: {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                    }
                }
            }
        }
    }

    private var weightCard: some View {
        VStack(spacing: 12) {
            // Status bar inside card
            HStack {
                Label(scale.connectionState.title, systemImage: scale.connectionState.icon)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(scale.connectionState.color)
                Spacer()
                if scale.isMeasuring {
                    ProgressView().tint(.teal)
                } else if scale.impedance > 0 {
                    Label("\(Int(scale.impedance)) Ω", systemImage: "bolt.heart")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.teal)
                }
            }
            .padding(.bottom, 2)
            
            Divider()
            
            // Weight display
            VStack(spacing: 4) {
                Text(scale.isStable ? "测量完成" : (scale.liveWeight > 0 ? "正在测量..." : "请赤脚站上体脂秤"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: "%.2f", scale.liveWeight))
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                    Text("kg").font(.title3).fontWeight(.semibold)
                }
            }
            .padding(.vertical, 4)
        }
        .padding()
        .background(LinearGradient(colors: [.teal.opacity(0.18), .mint.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 22))
    }

    private func metricGrid(_ m: BodyMeasurement) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            MetricTile(title: "BMI", valueString: String(format: "%.2f", m.bmi), icon: "figure.stand")
            MetricTile(title: "体脂率/量", valueString: String(format: "%.1f%% / %.1f kg", m.bodyFat, m.bodyFatMass), icon: "drop.fill")
            MetricTile(title: "肌肉率/量", valueString: String(format: "%.1f%% / %.1f kg", m.musclePercent, m.muscle), icon: "figure.strengthtraining.traditional")
            MetricTile(title: "骨骼肌率/量", valueString: String(format: "%.1f%% / %.1f kg", m.skeletalMusclePercent, m.skeletalMuscleMass), icon: "figure.core.training")
            MetricTile(title: "体水分率/量", valueString: String(format: "%.1f%% / %.1f kg", m.water, m.waterMass), icon: "water.waves")
            MetricTile(title: "蛋白质率/量", valueString: String(format: "%.1f%% / %.1f kg", m.protein, m.proteinMass), icon: "leaf.fill")
            MetricTile(title: "骨量率/量", valueString: String(format: "%.1f%% / %.1f kg", m.boneMassPercent, m.boneMass), icon: "shield.fill")
            MetricTile(title: "皮下脂肪率/量", valueString: String(format: "%.1f%% / %.1f kg", m.subcutaneousFatPercent, m.subcutaneousFatMass), icon: "drop.triangle.fill")
        }
    }

    private var measuringHint: some View {
        EmptyStateView(title: "等待测量数据", icon: "figure.walk", message: "连接体脂秤后，赤脚站稳即可自动计算身体指标。")
            .frame(maxHeight: .infinity)
    }
}

struct EmptyStateView: View {
    let title: String
    let icon: String
    let message: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 34)).foregroundStyle(.teal)
            Text(title).font(.headline)
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 32)
    }
}

struct MetricTile: View {
    let title: String; let valueString: String; let icon: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).foregroundStyle(.teal)
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(valueString).font(.headline).fontWeight(.bold)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(15).background(.background, in: RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).stroke(.teal.opacity(0.12)))
    }
}

struct HistoryView: View {
    @EnvironmentObject private var scale: ScaleManager
    var body: some View {
        NavigationStack {
            List {
                if scale.history.isEmpty { EmptyStateView(title: "还没有测量记录", icon: "calendar.badge.clock", message: "完成首次测量后，记录将保存在这里。") }
                ForEach(scale.history) { item in
                    NavigationLink(destination: MeasurementDetailView(measurement: item)) {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(item.memberName ?? "本人").fontWeight(.semibold)
                                Text(item.date, format: .dateTime.year().month().day().hour().minute())
                                Text("BMI \(item.bmi, specifier: "%.2f") · 体脂 \(item.bodyFat, specifier: "%.1f")%")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(item.weight, specifier: "%.2f") kg")
                                .fontWeight(.semibold)
                        }
                    }
                }.onDelete { scale.removeHistory(at: $0) }
            }.navigationTitle("测量历史")
        }
    }
}

struct MeasurementDetailView: View {
    let measurement: BodyMeasurement
    
    var body: some View {
        VStack(spacing: 16) {
            // Combined Header, Weight, BMI, and Impedance Card
            VStack(spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(measurement.memberName ?? "本人")
                            .font(.title3)
                            .fontWeight(.bold)
                        Text(measurement.date, format: .dateTime.year().month().day().hour().minute())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if measurement.impedance > 0 {
                        Label("\(Int(measurement.impedance)) Ω", systemImage: "bolt.heart")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(.teal)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.teal.opacity(0.12), in: Capsule())
                    }
                }
                
                Divider().padding(.vertical, 2)
                
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("测量体重").font(.caption).foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(String(format: "%.2f", measurement.weight))
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                            Text("kg").font(.subheadline).fontWeight(.semibold)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("身体质量指数").font(.caption).foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(String(format: "%.2f", measurement.bmi))
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                            Text("BMI").font(.subheadline).fontWeight(.semibold)
                        }
                    }
                }
            }
            .padding()
            .background(LinearGradient(colors: [.teal.opacity(0.15), .mint.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 20))
            
            // Grid of metrics (compact)
            VStack(alignment: .leading, spacing: 8) {
                Text("身体指标详情").font(.headline).foregroundStyle(.secondary).padding(.leading, 4)
                
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    MetricTile(title: "体脂率/量", valueString: String(format: "%.1f%% / %.1f kg", measurement.bodyFat, measurement.bodyFatMass), icon: "drop.fill")
                    MetricTile(title: "肌肉率/量", valueString: String(format: "%.1f%% / %.1f kg", measurement.musclePercent, measurement.muscle), icon: "figure.strengthtraining.traditional")
                    MetricTile(title: "骨骼肌率/量", valueString: String(format: "%.1f%% / %.1f kg", measurement.skeletalMusclePercent, measurement.skeletalMuscleMass), icon: "figure.core.training")
                    MetricTile(title: "体水分率/量", valueString: String(format: "%.1f%% / %.1f kg", measurement.water, measurement.waterMass), icon: "water.waves")
                    MetricTile(title: "蛋白质率/量", valueString: String(format: "%.1f%% / %.1f kg", measurement.protein, measurement.proteinMass), icon: "leaf.fill")
                    MetricTile(title: "骨量率/量", valueString: String(format: "%.1f%% / %.1f kg", measurement.boneMassPercent, measurement.boneMass), icon: "shield.fill")
                    MetricTile(title: "皮下脂肪率/量", valueString: String(format: "%.1f%% / %.1f kg", measurement.subcutaneousFatPercent, measurement.subcutaneousFatMass), icon: "drop.triangle.fill")
                }
            }
            Spacer()
        }
        .padding()
        .navigationTitle("测量详情")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct PairingView: View {
    @EnvironmentObject private var scale: ScaleManager
    @AppStorage("afu.hasPairedScale") private var hasPairedScale = false
    
    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "scalemass").font(.system(size: 48)).foregroundStyle(.teal)
                        Text("连接你的体脂秤").font(.title2).fontWeight(.bold)
                        Text("请打开手机蓝牙，并让体脂秤保持在附近。首次使用需先完成设备连接。")
                            .multilineTextAlignment(.center).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 18)
                    .listRowBackground(Color.clear)
                }
                
                Section { Button { scale.startScan(manual: true) } label: { Label(scale.isScanning ? "正在搜索体脂秤…" : "重新搜索", systemImage: "magnifyingglass") } } footer: { Text("仅显示名称以 AFU-WL 开头、且符合协议特征的设备。") }
                if !scale.discoveredDevices.isEmpty { Section("发现的设备") { ForEach(scale.discoveredDevices) { d in Button { scale.connect(d) } label: { HStack { VStack(alignment: .leading) { Text(d.name); Text(d.identifier).font(.caption).foregroundStyle(.secondary) }; Spacer(); Text("\(d.rssi) dBm").font(.caption) } } } } }
            }
            .navigationTitle("设备配对")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("跳过") { hasPairedScale = true }
                }
            }
            .task { scale.startScan() }
        }
    }
}

struct HealthSyncView: View {
    @EnvironmentObject private var scale: ScaleManager
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UUID> = []
    @State private var initialized = false
    @State private var syncing = false
    @State private var resultMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if scale.pendingHealthItems.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
                        Text("已全部同步").font(.headline)
                        Text("开启的字段没有未同步的记录。").font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    List {
                        Section("未同步记录（\(scale.pendingHealthItems.count) 条）") {
                            ForEach(scale.pendingHealthItems, id: \.measurement.id) { item in
                                Button { toggle(item.measurement.id) } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        Image(systemName: selected.contains(item.measurement.id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selected.contains(item.measurement.id) ? .teal : .secondary)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.measurement.date.formatted(date: .abbreviated, time: .shortened))
                                                .foregroundStyle(.primary)
                                            Text(item.fields.map { "\($0.title) \($0.displayValue(for: item.measurement))" }.joined(separator: " · "))
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("同步到 Apple 健康")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if !scale.pendingHealthItems.isEmpty {
                    ToolbarItem(placement: .bottomBar) {
                        HStack {
                            Button("全部同步") { sync(items: scale.pendingHealthItems) }
                                .disabled(syncing)
                            Spacer()
                            if syncing { ProgressView() }
                            Spacer()
                            Button("同步所选（\(selected.count)）") {
                                sync(items: scale.pendingHealthItems.filter { selected.contains($0.measurement.id) })
                            }
                            .disabled(syncing || selected.isEmpty)
                        }
                    }
                }
            }
            .alert("同步结果", isPresented: Binding(get: { resultMessage != nil }, set: { if !$0 { resultMessage = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(resultMessage ?? "") }
            .onAppear {
                if !initialized {
                    selected = Set(scale.pendingHealthItems.map(\.measurement.id))
                    initialized = true
                }
            }
        }
    }
    private func toggle(_ id: UUID) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }
    private func sync(items: [(measurement: BodyMeasurement, fields: [HealthField])]) {
        guard !items.isEmpty else { return }
        syncing = true
        scale.syncHealth(items: items) { success in
            syncing = false
            selected.subtract(items.map(\.measurement.id))
            resultMessage = success
                ? (scale.pendingHealthItems.isEmpty ? "同步成功，已全部同步。" : "同步成功。")
                : "同步失败，请确认已在系统设置中允许写入 Apple 健康。"
        }
    }
}

struct ProfileView: View {
    @EnvironmentObject private var profile: UserProfile
    @EnvironmentObject private var scale: ScaleManager
    @AppStorage("afu.hasPairedScale") private var hasPairedScale = false
    @AppStorage("afu.healthSyncEnabled.v2") private var healthSyncEnabled = false
    @AppStorage("afu.healthAutoSync") private var healthAutoSync = false
    @State private var showingAddMember = false
    @State private var showingDeleteAll = false
    @State private var showingHealthSync = false
    var body: some View {
        NavigationStack { Form {
            Section("我的设备") {
                Button { scale.connectIfNeeded() } label: {
                    HStack {
                        Image(systemName: "scalemass").foregroundStyle(.teal)
                        VStack(alignment: .leading) {
                            Text(scale.deviceName ?? "AFU Welland 体脂秤").foregroundStyle(.primary)
                            Text(scale.connectionState == .idle ? "未连接 · 点击连接" : scale.connectionState.title)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Circle().fill(scale.connectionState.color).frame(width: 9, height: 9)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                Button { scale.reconnect() } label: { Label("重新连接", systemImage: "arrow.clockwise") }
                Button(role: .destructive) { scale.unpair(); hasPairedScale = false } label: { Label("更换体脂秤", systemImage: "arrow.triangle.2.circlepath") }
            }
            Section("个人资料") { Picker("性别", selection: $profile.sex) { Text("女").tag(Sex.female); Text("男").tag(Sex.male) }; DatePicker("出生日期", selection: $profile.birthDate, in: ...Date(), displayedComponents: .date); Stepper("身高 \(Int(profile.height)) cm", value: $profile.height, in: 100...230) }
            Section {
                ForEach(profile.members) { member in
                    HStack { Image(systemName: "person.crop.circle").foregroundStyle(.teal); Text(member.name); Spacer(); Text(member.sex == .female ? "女" : "男").font(.caption).foregroundStyle(.secondary) }
                }
                .onDelete { profile.removeMembers(at: $0) }
                Button { showingAddMember = true } label: { Label("添加家庭成员", systemImage: "person.badge.plus") }
            } header: {
                Text("家庭成员")
            } footer: {
                Text("测量完成后会按成员近期体重和参考体重自动归属记录。")
            }
            Section("Apple 健康") {
                Toggle("同步到 Apple 健康", isOn: $healthSyncEnabled)
                if healthSyncEnabled {
                    Toggle("自动同步新测量", isOn: $healthAutoSync)
                    Text(healthAutoSync ? "测量完成后自动写入 Apple 健康。" : "默认手工同步：测量后到下方同步数据里确认再同步。")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(HealthField.allCases) { field in
                        Toggle(field.title, isOn: Binding(
                            get: { scale.isHealthFieldEnabled(field) },
                            set: { scale.setHealthField(field, enabled: $0) }))
                    }
                    Button { showingHealthSync = true } label: {
                        HStack {
                            Label("同步数据", systemImage: "heart.fill")
                            Spacer()
                            if scale.pendingHealthItems.isEmpty {
                                Text("已全部同步").font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("\(scale.pendingHealthItems.count) 条未同步").font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }
                }
            }
            Section("说明") { Text("测量记录保存在本机。Apple 健康同步默认关闭；开启后默认手工确认同步，也可打开自动同步。体脂率为健康参考数据，不替代医疗诊断。") }
            #if DEBUG
            Section("调试日志") {
                Button("清空日志", role: .destructive) { scale.clearDebugLogs() }
                if scale.debugLogs.isEmpty {
                    Text("暂无日志").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(scale.debugLogs, id: \.self) { log in
                        Text(log)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }
            #endif
            Section("数据") {
                Button("删除全部本地数据", role: .destructive) { showingDeleteAll = true }
            }
        }.navigationTitle("我的资料")
            .confirmationDialog("删除全部本地数据？", isPresented: $showingDeleteAll, titleVisibility: .visible) {
                Button("删除", role: .destructive) { profile.clearAll(); scale.clearAllData(); hasPairedScale = false }
                Button("取消", role: .cancel) {}
            } message: { Text("测量记录、家庭成员和设备配对都会被删除，无法恢复。") }
            .sheet(isPresented: $showingAddMember) { AddFamilyMemberView { profile.addMember($0) } }
            .sheet(isPresented: $showingHealthSync) { HealthSyncView() }
        }
    }
}

struct AddFamilyMemberView: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (FamilyMember) -> Void
    @State private var name = ""
    @State private var sex: Sex = .female
    @State private var height = 165.0
    private let referenceWeight: Double
    @State private var birthDate = Calendar.current.date(byAdding: .year, value: -28, to: .now) ?? .now
    init(referenceWeight: Double? = nil, onSave: @escaping (FamilyMember) -> Void) {
        self.onSave = onSave
        self.referenceWeight = referenceWeight ?? 0
    }
    var body: some View {
        NavigationStack { Form {
            TextField("称呼", text: $name)
                .onChange(of: name) { newName in if newName.count > 32 { name = String(newName.prefix(32)) } }
            Picker("性别", selection: $sex) { Text("女").tag(Sex.female); Text("男").tag(Sex.male) }
            DatePicker("出生日期", selection: $birthDate, in: ...Date(), displayedComponents: .date)
            Stepper("身高 \(Int(height)) cm", value: $height, in: 100...230)
        }
        .navigationTitle("添加成员")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("保存") { onSave(FamilyMember(name: name.isEmpty ? "家庭成员" : name, sex: sex, height: height, birthDate: birthDate, referenceWeight: referenceWeight)); dismiss() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty) } }
        }
    }
}

#Preview("主界面") {
    ContentView()
        .environmentObject(ScaleManager())
        .environmentObject(UserProfile())
}

enum Sex: String, CaseIterable, Codable { case female, male }

struct FamilyMember: Identifiable, Codable {
    let id: UUID
    var name: String
    var sex: Sex
    var height: Double
    var birthDate: Date
    var referenceWeight: Double
    init(id: UUID = UUID(), name: String, sex: Sex, height: Double, birthDate: Date, referenceWeight: Double) { self.id = id; self.name = name; self.sex = sex; self.height = height; self.birthDate = birthDate; self.referenceWeight = referenceWeight }
    var age: Int { min(max(Calendar.current.dateComponents([.year], from: birthDate, to: .now).year ?? 28, 0), 120) }
}

private struct PrimaryProfile: Codable { var sex: Sex; var height: Double; var birthDate: Date }

@MainActor final class UserProfile: ObservableObject {
    @Published var sex: Sex = .female { didSet { savePrimary() } }
    @Published var height: Double = 165 { didSet { savePrimary() } }
    @Published var birthDate = Calendar.current.date(byAdding: .year, value: -28, to: .now) ?? .now { didSet { savePrimary() } }
    @Published var members: [FamilyMember] = []
    var age: Int { min(max(Calendar.current.dateComponents([.year], from: birthDate, to: .now).year ?? 28, 0), 120) }
    private let primaryID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    init() {
        if let saved = SecureStore.load([FamilyMember].self, file: "members.json", legacyKey: "afu.family.members") { members = Array(saved.prefix(20)) }
        if let primary = SecureStore.load(PrimaryProfile.self, file: "primary-profile.json", legacyKey: nil) {
            sex = primary.sex; height = min(max(primary.height, 100), 230); birthDate = min(primary.birthDate, .now)
        }
    }
    var primaryMember: FamilyMember { FamilyMember(id: primaryID, name: "本人", sex: sex, height: height, birthDate: birthDate, referenceWeight: 60) }
    func addMember(_ member: FamilyMember) {
        guard members.count < 20 else { return }
        var member = member
        member.name = String(member.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        if member.name.isEmpty { member.name = "家庭成员" }
        member.height = min(max(member.height, 100), 230)
        member.birthDate = min(member.birthDate, .now)
        members.append(member); saveMembers()
    }
    func clearAll() {
        members = []; sex = .female; height = 165
        birthDate = Calendar.current.date(byAdding: .year, value: -28, to: .now) ?? .now
        SecureStore.remove(file: "members.json", legacyKey: "afu.family.members")
        SecureStore.remove(file: "primary-profile.json", legacyKey: nil)
    }
    private func savePrimary() {
        SecureStore.save(PrimaryProfile(sex: sex, height: height, birthDate: birthDate), file: "primary-profile.json")
    }
    func removeMembers(at offsets: IndexSet) { members.remove(atOffsets: offsets); saveMembers() }
    func matchedMember(for weight: Double, history: [BodyMeasurement]) -> FamilyMember {
        let candidates = [primaryMember] + members
        let ranked = candidates.map { member -> (FamilyMember, Double) in
            let records = history.filter { $0.memberID == member.id }.prefix(3)
            let reference = records.isEmpty ? member.referenceWeight : records.map(\.weight).reduce(0, +) / Double(records.count)
            return (member, abs(reference - weight))
        }
        return ranked.min(by: { $0.1 < $1.1 })?.0 ?? primaryMember
    }
    func shouldSuggestNewMember(for weight: Double, history: [BodyMeasurement]) -> Bool {
        let candidates = [primaryMember] + members
        let smallestDifference = candidates.map { member -> Double in
            let records = history.filter { $0.memberID == member.id }.prefix(3)
            let reference = records.isEmpty ? member.referenceWeight : records.map(\.weight).reduce(0, +) / Double(records.count)
            return abs(reference - weight)
        }.min() ?? 0
        return smallestDifference > 7
    }
    private func saveMembers() { SecureStore.save(members, file: "members.json") }
}

/// Health-related data lives in Application Support with iOS file protection
/// (encrypted at rest until first unlock) and is excluded from backups,
/// instead of plaintext UserDefaults. Legacy UserDefaults data is migrated
/// once and then removed.
enum SecureStore {
    private static func url(for file: String) -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent(file)
    }
    static func load<T: Codable>(_ type: T.Type, file: String, legacyKey: String?) -> T? {
        if let url = url(for: file), let data = try? Data(contentsOf: url),
           let value = try? JSONDecoder().decode(T.self, from: data) { return value }
        if let legacyKey, let data = UserDefaults.standard.data(forKey: legacyKey),
           let value = try? JSONDecoder().decode(T.self, from: data) {
            save(value, file: file)
            UserDefaults.standard.removeObject(forKey: legacyKey)
            return value
        }
        return nil
    }
    static func save<T: Encodable>(_ value: T, file: String) {
        guard let url = url(for: file), let data = try? JSONEncoder().encode(value) else { return }
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var protectedURL = url
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try? protectedURL.setResourceValues(values)
    }
    static func remove(file: String, legacyKey: String?) {
        if let url = url(for: file) { try? FileManager.default.removeItem(at: url) }
        if let legacyKey { UserDefaults.standard.removeObject(forKey: legacyKey) }
    }
}

struct BodyMeasurement: Identifiable, Codable {
    let id: UUID; let date: Date; let weight: Double; let impedance: Double; let bmi: Double; let bodyFat: Double; let muscle: Double; let water: Double; let protein: Double; let boneMass: Double; let memberID: UUID?; let memberName: String?
    
    // Computed Properties for UI to show all required metrics (both percentage and mass)
    var bodyFatMass: Double { weight * (bodyFat / 100.0) }
    var musclePercent: Double { weight > 0 ? (muscle / weight) * 100.0 : 0.0 }
    var skeletalMusclePercent: Double { musclePercent * 0.526 }
    var skeletalMuscleMass: Double { muscle * 0.526 }
    var waterMass: Double { weight * (water / 100.0) }
    var proteinMass: Double { weight * (protein / 100.0) }
    var boneMassPercent: Double { weight > 0 ? (boneMass / weight) * 100.0 : 0.0 }
    var subcutaneousFatPercent: Double { bodyFat * 0.72 }
    var subcutaneousFatMass: Double { weight * (subcutaneousFatPercent / 100.0) }
}

struct DiscoveredScale: Identifiable { let peripheral: CBPeripheral; let name: String; let identifier: String; let rssi: Int; var id: UUID { peripheral.identifier } }

enum ConnectionState: Equatable { case bluetoothOff, idle, scanning, connecting, connected, measuring
    var title: String { switch self { case .bluetoothOff: "蓝牙未开启"; case .idle: "等待连接"; case .scanning: "正在搜索体脂秤"; case .connecting: "正在连接"; case .connected: "已连接，等待上秤"; case .measuring: "正在测量" } }
    var shortTitle: String { self == .connected || self == .measuring ? "已连接" : "未连接" }
    var detail: String { self == .bluetoothOff ? "请在系统设置中开启蓝牙" : "AFU Welland BLE" }
    var icon: String { self == .bluetoothOff ? "bluetooth.slash" : "dot.radiowaves.left.and.right" }
    var color: Color { self == .bluetoothOff ? .red : (self == .connected || self == .measuring ? .green : .orange) }
}

enum HealthField: String, CaseIterable, Identifiable {
    case weight, bodyFat, bmi, muscle
    var id: String { rawValue }
    var title: String {
        switch self {
        case .weight: return "体重"
        case .bodyFat: return "体脂率"
        case .bmi: return "BMI"
        case .muscle: return "肌肉量"
        }
    }
    var quantityType: HKQuantityType {
        switch self {
        case .weight: return HKQuantityType(.bodyMass)
        case .bodyFat: return HKQuantityType(.bodyFatPercentage)
        case .bmi: return HKQuantityType(.bodyMassIndex)
        case .muscle: return HKQuantityType(.leanBodyMass)
        }
    }
    func sample(for m: BodyMeasurement) -> HKQuantitySample {
        let (unit, value): (HKUnit, Double)
        switch self {
        case .weight: (unit, value) = (.gramUnit(with: .kilo), m.weight)
        case .bodyFat: (unit, value) = (.percent(), m.bodyFat / 100)
        case .bmi: (unit, value) = (.count(), m.bmi)
        case .muscle: (unit, value) = (.gramUnit(with: .kilo), m.muscle)
        }
        return HKQuantitySample(type: quantityType,
                                quantity: HKQuantity(unit: unit, doubleValue: value),
                                start: m.date, end: m.date,
                                metadata: [HKMetadataKeySyncIdentifier: "\(m.id.uuidString)-\(rawValue)",
                                           HKMetadataKeySyncVersion: 1])
    }
    func displayValue(for m: BodyMeasurement) -> String {
        switch self {
        case .weight: return String(format: "%.1f kg", m.weight)
        case .bodyFat: return String(format: "%.1f%%", m.bodyFat)
        case .bmi: return String(format: "%.1f", m.bmi)
        case .muscle: return String(format: "%.1f kg", m.muscle)
        }
    }
}

@MainActor final class ScaleManager: NSObject, ObservableObject {
    private let serviceUUID = CBUUID(string: "0000FFB0-0000-1000-8000-00805F9B34FB")
    private let dataCharacteristicUUID = CBUUID(string: "0000FFB2-0000-1000-8000-00805F9B34FB")
    private var scanTimeout: DispatchWorkItem?
    /// Automatic connection attempts are capped so a scale that stays
    /// unreachable is not chased forever; manual reconnect resets this.
    private var autoConnectAttempts = 0
    private let maxAutoConnectAttempts = 2
    private var lastConnectFailureAt: Date?
    private var suppressAutoReconnect = false
    private var connectAttemptID = 0
    private var pendingManualScan = false
    private var pendingManualReconnect = false
    private var pairedPeripheralID: String? {
        get { UserDefaults.standard.string(forKey: "afu.pairedPeripheralID") }
        set { UserDefaults.standard.set(newValue, forKey: "afu.pairedPeripheralID") }
    }
    private var central: CBCentralManager!
    private var activePeripheral: CBPeripheral?
    weak var profile: UserProfile?
    @Published var connectionState: ConnectionState = .idle
    @Published var discoveredDevices: [DiscoveredScale] = []
    @Published var liveWeight = 0.0
    @Published var impedance = 0.0
    @Published var currentMeasurement: BodyMeasurement?
    @Published var history: [BodyMeasurement] = []
    @Published var deviceName: String?
    @Published var isScanning = false
    @Published var isMeasuring = false
    @Published var isStable = false
    @Published var unrecognizedWeight: Double?
    @Published var pendingSyncPrompt: BodyMeasurement?
    @Published var debugLogs: [String] = []
    private var hasSavedMeasurement = false
    private var lastSavedWeight = 0.0
    private var lastSavedAt: Date?
    private var lastPacketAt: Date?
    private var stableCandidateWeight: Double?
    private var stableSince: Date?
    private var stableTimer: DispatchWorkItem?
    private var stableCandidateImpedance = 0.0
    private let healthStore = HKHealthStore()
    /// Per-field Apple Health switches (default on).
    @Published var healthFieldEnabled: [String: Bool] = [:] {
        didSet { UserDefaults.standard.set(healthFieldEnabled, forKey: "afu.healthFieldEnabled") }
    }
    /// "measurementID|field" keys already written to Apple Health.
    @Published var syncedHealthKeys: Set<String> = []

    func log(_ message: String) {
        #if DEBUG
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let timestamp = formatter.string(from: Date())
        debugLogs.insert("[\(timestamp)] \(message)", at: 0)
        if debugLogs.count > 100 {
            debugLogs.removeLast()
        }
        print("[ScaleManager] \(message)")
        #endif
    }
    
    func clearDebugLogs() {
        debugLogs = []
    }

    override init() {
        super.init()
        if UserDefaults.standard.bool(forKey: "afu.hasPairedScale"), pairedPeripheralID == nil {
            // Older versions paired with any AFU-WL device; require one manual
            // re-pairing so the scale is bound to a specific peripheral.
            UserDefaults.standard.set(false, forKey: "afu.hasPairedScale")
        }
        central = CBCentralManager(delegate: self, queue: .main); loadHistory()
        healthFieldEnabled = UserDefaults.standard.dictionary(forKey: "afu.healthFieldEnabled") as? [String: Bool] ?? [:]
        syncedHealthKeys = Set(SecureStore.load([String].self, file: "health-sync.json", legacyKey: nil) ?? [])
        log("ScaleManager initialized")
    }
    var isConnected: Bool { activePeripheral?.state == .connected }
    func startScan(manual: Bool = false, scanDevices: Bool? = nil) {
        let scanDevices = scanDevices ?? manual
        if manual {
            autoConnectAttempts = 0
            suppressAutoReconnect = false
        } else if let lastConnectFailureAt, Date().timeIntervalSince(lastConnectFailureAt) > 600 {
            // Long time since the last failure: allow a fresh round.
            autoConnectAttempts = 0
        }
        guard manual || autoConnectAttempts < maxAutoConnectAttempts else {
            isScanning = false
            if !isConnected { connectionState = .idle }
            return
        }
        // Already connected (or connecting): scanning again would flip the
        // UI back to "searching" even though data is flowing.
        if let activePeripheral, activePeripheral.state == .connected || activePeripheral.state == .connecting {
            if activePeripheral.state == .connected { isScanning = false }
            connectionState = activePeripheral.state == .connecting ? .connecting : (isMeasuring ? .measuring : .connected)
            return
        }
        if isScanning { return }
        discoveredDevices = []
        isScanning = scanDevices
        pendingManualScan = scanDevices
        guard central.state == .poweredOn else {
            if central.state == .unknown {
                connectionState = scanDevices ? .scanning : .connecting
            } else {
                connectionState = .bluetoothOff
            }
            return
        }
        // A scale still connected to the phone stops advertising, so a
        // scan would never find it after an app relaunch. Adopt the
        // already-connected paired peripheral first.
        if let pairedPeripheralID, let uuid = UUID(uuidString: pairedPeripheralID),
           let connected = central.retrieveConnectedPeripherals(withServices: [serviceUUID])
               .first(where: { $0.identifier == uuid }) {
            activePeripheral = connected
            connected.delegate = self
            deviceName = connected.name
            isScanning = false
            autoConnectAttempts = 0
            connectionState = .connected
            connected.discoverServices([serviceUUID])
            return
        }
        // Scanning for devices is manual only. Automatically, only try
        // a direct connection to the already-paired scale.
        let knownPaired: CBPeripheral? = {
            guard let pairedPeripheralID, let uuid = UUID(uuidString: pairedPeripheralID) else { return nil }
            return central.retrievePeripherals(withIdentifiers: [uuid]).first
        }()
        if !scanDevices && knownPaired == nil {
            isScanning = false
            connectionState = .idle
            return
        }
        autoConnectAttempts += 1
        if scanDevices {
            connectionState = .scanning
            central.scanForPeripherals(withServices: [serviceUUID], options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        } else {
            connectionState = .connecting
        }
        if let knownPaired {
            activePeripheral = knownPaired
            central.connect(knownPaired)
        }
        scheduleConnectTimeout()
    }
    /// 60s cap per connection attempt, keyed by attempt id so tab
    /// switches / foreground re-entry cannot cancel or revive it.
    private func scheduleConnectTimeout() {
        scanTimeout?.cancel()
        connectAttemptID += 1
        let attempt = connectAttemptID
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.connectAttemptID == attempt else { return }
            self.central.stopScan(); self.isScanning = false
            if self.isConnected {
                self.connectionState = self.isMeasuring ? .measuring : .connected
            } else {
                self.lastConnectFailureAt = .now
                if let pending = self.activePeripheral, pending.state == .connecting {
                    self.suppressAutoReconnect = true
                    self.central.cancelPeripheralConnection(pending)
                    self.activePeripheral = nil
                }
                self.log("[BLE] Connection attempt timed out (\(self.autoConnectAttempts)/\(self.maxAutoConnectAttempts))")
                if self.autoConnectAttempts < self.maxAutoConnectAttempts {
                    self.startScan()
                } else {
                    self.connectionState = .idle
                }
            }
        }
        scanTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: timeout)
    }
    /// Tap-to-connect: only starts when not already connected/connecting,
    /// so tapping during "正在连接" does not cancel the attempt.
    func connectIfNeeded() {
        guard !isConnected, activePeripheral?.state != .connecting else { return }
        startScan(manual: true, scanDevices: false)
    }
    func reconnect() {
        autoConnectAttempts = 0
        suppressAutoReconnect = false
        if let activePeripheral, activePeripheral.state == .connected || activePeripheral.state == .connecting {
            // Wait for didDisconnect before reconnecting; connecting
            // immediately lets the old disconnect callback kill the
            // new attempt.
            pendingManualReconnect = true
            connectionState = .connecting
            central.cancelPeripheralConnection(activePeripheral)
        } else {
            startScan(manual: true, scanDevices: false)
        }
    }
    func connect(_ device: DiscoveredScale, isManual: Bool = true) {
        central.stopScan(); scanTimeout?.cancel(); isScanning = false
        if isManual { pairedPeripheralID = device.peripheral.identifier.uuidString }
        connectionState = .connecting; activePeripheral = device.peripheral; central.connect(device.peripheral)
        scheduleConnectTimeout()
    }
    func unpair() {
        if let activePeripheral { central.cancelPeripheralConnection(activePeripheral) }
        activePeripheral = nil; pairedPeripheralID = nil; deviceName = nil
        discoveredDevices = []; connectionState = .idle
        UserDefaults.standard.set(false, forKey: "afu.hasPairedScale")
    }
    func clearAllData() {
        history = []; currentMeasurement = nil; debugLogs = []
        SecureStore.remove(file: "history.json", legacyKey: "afu.scale.history")
        syncedHealthKeys = []; SecureStore.remove(file: "health-sync.json", legacyKey: nil)
        unpair()
    }
    func removeHistory(at offsets: IndexSet) { history.remove(atOffsets: offsets); saveHistory() }
    private func finishMeasurement() {
        guard (2...300).contains(liveWeight), impedance == 0 || (100...3000).contains(impedance), let profile else { return }
        if hasSavedMeasurement {
            // A different stable weight, or a new stable reading well after
            // the last save, is a new measurement even if the scale never
            // sent an unstable/zero packet in between.
            let weightChanged = abs(liveWeight - lastSavedWeight) > 0.1
            let longEnough = lastSavedAt.map { Date().timeIntervalSince($0) > 60 } ?? true
            guard weightChanged || longEnough else { return }
        }
        hasSavedMeasurement = true
        lastSavedWeight = liveWeight
        lastSavedAt = .now
        let isNewMember = profile.shouldSuggestNewMember(for: liveWeight, history: history)
        let member = profile.matchedMember(for: liveWeight, history: history)
        let measurement = BodyAlgorithm.measure(weight: liveWeight, impedance: impedance, member: member)
        currentMeasurement = measurement
        history.insert(measurement, at: 0)
        if history.count > 1000 { history.removeLast(history.count - 1000) }
        if isNewMember && unrecognizedWeight == nil { unrecognizedWeight = liveWeight }
        saveHistory()
        syncToHealth(measurement, promptIfManual: true)
        log("[BLE] Stored stable measurement")
    }
    func clearUnrecognizedWeight() { unrecognizedWeight = nil }

    var healthSyncMasterEnabled: Bool {
        UserDefaults.standard.object(forKey: "afu.healthSyncEnabled.v2") as? Bool ?? false
    }
    func isHealthFieldEnabled(_ field: HealthField) -> Bool {
        healthFieldEnabled[field.rawValue] ?? true
    }
    func setHealthField(_ field: HealthField, enabled: Bool) {
        healthFieldEnabled[field.rawValue] = enabled
    }
    private func healthKey(_ m: BodyMeasurement, _ field: HealthField) -> String {
        "\(m.id.uuidString)|\(field.rawValue)"
    }
    /// Enabled fields of a measurement not yet written to Apple Health.
    func pendingHealthFields(for m: BodyMeasurement) -> [HealthField] {
        guard healthSyncMasterEnabled else { return [] }
        return HealthField.allCases.filter {
            isHealthFieldEnabled($0) && !syncedHealthKeys.contains(healthKey(m, $0))
        }
    }
    /// All measurements with at least one pending enabled field.
    var pendingHealthItems: [(measurement: BodyMeasurement, fields: [HealthField])] {
        history.compactMap { m in
            let fields = pendingHealthFields(for: m)
            return fields.isEmpty ? nil : (m, fields)
        }
    }

    /// Write the given fields of the given measurements to Apple Health.
    /// Sync identifier per measurement+field, so re-syncing replaces
    /// instead of duplicating. Marks keys synced only on success.
    func syncHealth(items: [(measurement: BodyMeasurement, fields: [HealthField])],
                    completion: @escaping (Bool) -> Void) {
        let items = items.filter { !$0.fields.isEmpty }
        guard !items.isEmpty else { completion(true); return }
        guard HKHealthStore.isHealthDataAvailable() else { completion(false); return }
        let types: Set<HKSampleType> = Set(items.flatMap { $0.fields.map { $0.quantityType as HKSampleType } })
        healthStore.requestAuthorization(toShare: types, read: []) { [weak self] granted, _ in
            guard granted, let self else { completion(false); return }
            let samples = items.flatMap { item in item.fields.map { $0.sample(for: item.measurement) } }
            self.healthStore.save(samples) { success, _ in
                Task { @MainActor in
                    if success {
                        for item in items {
                            for field in item.fields {
                                self.syncedHealthKeys.insert(self.healthKey(item.measurement, field))
                            }
                        }
                        SecureStore.save(Array(self.syncedHealthKeys), file: "health-sync.json")
                    }
                    completion(success)
                }
            }
        }
    }
    /// Auto-sync a fresh measurement only when the user turned on
    /// 自动同步; default is manual sync after confirmation.
    func syncToHealth(_ measurement: BodyMeasurement, promptIfManual: Bool = false) {
        let fields = pendingHealthFields(for: measurement)
        guard !fields.isEmpty else { return }
        if UserDefaults.standard.bool(forKey: "afu.healthAutoSync") {
            syncHealth(items: [(measurement, fields)]) { _ in }
        } else if promptIfManual {
            // Manual mode: ask after the measurement completes.
            pendingSyncPrompt = measurement
        }
    }
    func confirmPendingSync() {
        guard let measurement = pendingSyncPrompt else { return }
        pendingSyncPrompt = nil
        let fields = pendingHealthFields(for: measurement)
        guard !fields.isEmpty else { return }
        syncHealth(items: [(measurement, fields)]) { _ in }
    }
    func dismissPendingSync() { pendingSyncPrompt = nil }
    func syncAllHistoryToHealth(completion: @escaping (Bool) -> Void = { _ in }) {
        syncHealth(items: pendingHealthItems, completion: completion)
    }
    func assignUnrecognizedMeasurement(to member: FamilyMember) {
        guard let measurement = currentMeasurement, let index = history.firstIndex(where: { $0.id == measurement.id }) else { return }
        let updated = BodyMeasurement(id: measurement.id, date: measurement.date, weight: measurement.weight, impedance: measurement.impedance, bmi: measurement.bmi, bodyFat: measurement.bodyFat, muscle: measurement.muscle, water: measurement.water, protein: measurement.protein, boneMass: measurement.boneMass, memberID: member.id, memberName: member.name)
        currentMeasurement = updated; history[index] = updated; saveHistory()
    }
    private func saveHistory() { SecureStore.save(history, file: "history.json") }
    private func loadHistory() {
        if let saved = SecureStore.load([BodyMeasurement].self, file: "history.json", legacyKey: "afu.scale.history") {
            history = Array(saved.prefix(1000))
        }
    }
}

extension ScaleManager: @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        log("[BLE] Central manager state updated: \(central.state.rawValue)")
        if central.state == .poweredOn {
            if isConnected {
                connectionState = isMeasuring ? .measuring : .connected
            } else if isScanning || connectionState == .connecting {
                let scan = pendingManualScan
                isScanning = false
                startScan(scanDevices: scan)
            } else {
                connectionState = .idle
            }
        } else {
            connectionState = .bluetoothOff
            isScanning = false
        }
    }
    
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? "未知设备"
        let manufacturerData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let isAFU = Self.isAFUAdvertisement(manufacturerData)
        let matchesPrefix = name.uppercased().hasPrefix("AFU-WL")
        
        guard matchesPrefix, isAFU else { return }
        if UserDefaults.standard.bool(forKey: "afu.hasPairedScale") {
            // Only the manually paired scale may auto-connect; any other
            // AFU-WL advertiser is ignored.
            guard pairedPeripheralID == peripheral.identifier.uuidString else { return }
            connect(DiscoveredScale(peripheral: peripheral, name: name, identifier: peripheral.identifier.uuidString, rssi: RSSI.intValue), isManual: false)
            return
        }
        if discoveredDevices.count < 20, !discoveredDevices.contains(where: { $0.id == peripheral.identifier }) {
            discoveredDevices.append(DiscoveredScale(peripheral: peripheral, name: name, identifier: peripheral.identifier.uuidString, rssi: RSSI.intValue))
        }
    }
    
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral.identifier == activePeripheral?.identifier else { return }
        deviceName = peripheral.name
        if pairedPeripheralID == peripheral.identifier.uuidString {
            UserDefaults.standard.set(true, forKey: "afu.hasPairedScale")
        }
        connectionState = .connected
        autoConnectAttempts = 0
        peripheral.delegate = self
        log("[BLE] Discovering services for: \(serviceUUID)")
        peripheral.discoverServices([serviceUUID])
    }
    
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == activePeripheral?.identifier else { return }
        log("[BLE] Failed to connect")
        activePeripheral = nil
        lastConnectFailureAt = .now
        connectionState = .idle
    }
    
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == activePeripheral?.identifier else { return }
        log("[BLE] Disconnected")
        connectionState = .idle
        activePeripheral = nil
        liveWeight = 0.0
        impedance = 0.0
        // Keep a pending stable candidate: if the scale disconnects
        // right after the stable packet, the 2s timer still saves it.
        // isStable stays as-is for that check; a reconnect starts fresh
        // via the measuring/zero packets.
        if stableCandidateWeight == nil { isStable = false }
        isMeasuring = false
        hasSavedMeasurement = false
        // No automatic scanning/reconnect after a disconnect; the user
        // reconnects manually, or foregrounding retries a direct connect.
        suppressAutoReconnect = false
        if pendingManualReconnect {
            pendingManualReconnect = false
            startScan(manual: true, scanDevices: false)
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error = error {
            log("[BLE] Service discovery error: \(error.localizedDescription)")
            return
        }
        guard let services = peripheral.services else {
            log("[BLE] No services discovered")
            return
        }
        services.filter { $0.uuid == serviceUUID }.forEach { service in
            peripheral.discoverCharacteristics([dataCharacteristicUUID], for: service)
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error = error {
            log("[BLE] Characteristics discovery error: \(error.localizedDescription)")
            return
        }
        guard let characteristics = service.characteristics else {
            log("[BLE] No characteristics discovered for service: \(service.uuid)")
            return
        }
        characteristics.filter { $0.uuid == dataCharacteristicUUID && ($0.properties.contains(.notify) || $0.properties.contains(.indicate)) }.forEach { characteristic in
            peripheral.setNotifyValue(true, for: characteristic)
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            log("[BLE] Error updating value for characteristic \(characteristic.uuid): \(error.localizedDescription)")
            return
        }
        guard characteristic.uuid == dataCharacteristicUUID,
              peripheral.identifier == activePeripheral?.identifier,
              let data = characteristic.value else { return }
        receive(data)
    }
    
    private static func isAFUAdvertisement(_ data: Data?) -> Bool {
        guard let data, data.count >= 7 else { return false }
        return data[0] == 0xAC
    }
    
    
    /// Only record once the on-scale weight has stayed stable
    /// (within 0.05 kg) for at least 2 seconds with valid impedance,
    /// so a premature "stable" packet does not save a wrong value.
    private func cancelStableTimer() {
        stableTimer?.cancel()
        stableTimer = nil
    }

    private func updateStabilityAndMaybeFinish() {
        guard isStable, liveWeight >= 2 else {
            stableCandidateWeight = nil
            stableSince = nil
            stableCandidateImpedance = 0
            cancelStableTimer()
            return
        }
        if impedance > 0 { stableCandidateImpedance = impedance }
        if let candidate = stableCandidateWeight, abs(liveWeight - candidate) <= 0.05 {
            if let stableSince, Date().timeIntervalSince(stableSince) >= 2, impedance > 0 {
                cancelStableTimer()
                finishMeasurement()
            }
            // Otherwise the timer scheduled when this candidate started
            // fires at the 2s mark even if the scale stops sending
            // packets (or disconnects) before another packet arrives.
        } else {
            stableCandidateWeight = liveWeight
            stableSince = .now
            cancelStableTimer()
            let candidate = liveWeight
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isStable,
                      self.stableCandidateWeight == candidate,
                      self.stableCandidateImpedance > 0 else { return }
                // No step-off/unstable packet arrived in the window, so
                // the candidate is still the measurement even if the
                // scale stopped notifying or disconnected (which zeroes
                // liveWeight/impedance). Restore the snapshot and save.
                self.liveWeight = candidate
                self.impedance = self.stableCandidateImpedance
                self.finishMeasurement()
            }
            stableTimer = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.05, execute: work)
        }
    }

    private func receive(_ data: Data) {
        guard let packet = AFUPacket(data: data) else { return }
        if let lastPacketAt, Date().timeIntervalSince(lastPacketAt) > 15 {
            hasSavedMeasurement = false
        }
        lastPacketAt = .now
        switch packet.type {
        case .weight:
            liveWeight = packet.weight
            isStable = packet.stable
            isMeasuring = !packet.stable
            connectionState = packet.stable ? .connected : .measuring

            if liveWeight < 1.0 {
                // Stepped off: drop this session's impedance so the next
                // person cannot be saved with the previous impedance.
                impedance = 0
            }
            if isMeasuring && liveWeight > 3.0 && hasSavedMeasurement {
                // A new measuring phase after a saved measurement is a
                // new session; its impedance has not arrived yet.
                impedance = 0
            }
            if liveWeight < 1.0 || isMeasuring {
                hasSavedMeasurement = false
            }
            if isMeasuring && liveWeight > 3.0 {
                currentMeasurement = nil
            }
            
            // Extract impedance from the same D5 packet if present
            if packet.raw.first == 0xAC && packet.impedance > 0 {
                impedance = packet.impedance
            }
            updateStabilityAndMaybeFinish()
        case .impedance:
            impedance = packet.impedance
            if isStable { updateStabilityAndMaybeFinish() }
        case .history:
            if let item = packet.historyMeasurement(profile: profile, history: history) {
                let isDuplicate = history.first.map {
                    $0.weight == item.weight && $0.impedance == item.impedance
                        && item.date.timeIntervalSince($0.date) < 60
                } ?? false
                if !isDuplicate {
                    history.insert(item, at: 0)
                    if history.count > 1000 { history.removeLast(history.count - 1000) }
                    saveHistory()
                    syncToHealth(item)
                }
            }
        case .settings:
            log("[BLE] Settings packet - ignored")
            break
        }
    }
}

struct AFUPacket {
    enum Kind { case weight, impedance, history, settings }
    let type: Kind; let raw: Data
    
    init?(data: Data) {
        guard data.count >= 20, data.first == 0xAC else {
            // Fallback for original standard AFU packets (without wrapper)
            guard let first = data.first else { return nil }
            raw = data
            switch first {
            case 0xD5: type = .weight
            case 0xD6: type = .impedance
            case 0xD8: type = .history
            case 0xDF: type = .settings
            default: return nil
            }
            return
        }
        
        raw = data
        let opcode = data[18]
        switch opcode {
        case 0xD5: type = .weight
        case 0xD6: type = .impedance
        case 0xD8: type = .history
        case 0xDF: type = .settings
        default: return nil
        }
    }
    
    private var payload32: UInt32 {
        guard raw.count >= 5 else { return 0 }
        return UInt32(raw[1]) | UInt32(raw[2]) << 8 | UInt32(raw[3]) << 16 | UInt32(raw[4]) << 24
    }
    
    var stable: Bool {
        if raw.first == 0xAC {
            // Status byte at index 6: 0x02 indicates stable
            return raw.count >= 7 && raw[6] == 0x02 && weight > 0
        } else {
            return payload32 & 0x8000_0000 != 0
        }
    }
    
    var weight: Double {
        if raw.first == 0xAC {
            // 3-byte weight encoding: rawVal = (raw[3] - 0x68) * 65536 + raw[4] * 256 + raw[5]
            // weight(kg) = rawVal / 1000
            // e.g. 82.05kg → raw[3]=0x69, raw[4]=0x40, raw[5]=0x82 → (1*65536+0x4082)/1000=82.05
            guard raw.count >= 6, raw[3] >= 0x68 else { return 0.0 }
            let base = UInt32(raw[3] - 0x68)
            let rawVal = (base << 16) | (UInt32(raw[4]) << 8) | UInt32(raw[5])
            let kg = Double(rawVal) / 1000.0
            return kg <= 300 ? kg : 0
        } else {
            let kg = Double(payload32 & 0x0003_FFFF) / 1000.0
            return kg <= 300 ? kg : 0
        }
    }
    
    var impedance: Double {
        if raw.first == 0xAC {
            if raw.count >= 10 && raw[18] == 0xD5 {
                // In D5 weight packet, impedance is at index 8 and 9 (Big Endian)
                let adc = Double(UInt16(raw[9]) | UInt16(raw[8]) << 8)
                let ohm = adc >= 1500 ? adc * 0.88 : adc
            return (100...3000).contains(ohm) ? ohm : 0
            } else {
                // In D6 impedance packet, it's at index 2 and 3 (Little Endian)
                guard raw.count >= 4 else { return 0 }
                let adc = Double(UInt16(raw[2]) | UInt16(raw[3]) << 8)
                let ohm = adc >= 1500 ? adc * 0.88 : adc
            return (100...3000).contains(ohm) ? ohm : 0
            }
        } else {
            guard raw.count >= 3 else { return 0 }
            let adc = Double(UInt16(raw[1]) | UInt16(raw[2]) << 8)
            let ohm = adc >= 1500 ? adc * 0.88 : adc
            return (100...3000).contains(ohm) ? ohm : 0
        }
    }
    
    @MainActor func historyMeasurement(profile: UserProfile?, history: [BodyMeasurement]) -> BodyMeasurement? {
        guard let profile else { return nil }
        let kg = weight
        guard (2...300).contains(kg) else { return nil }
        let member = profile.matchedMember(for: kg, history: history)
        
        let imp: Double
        if raw.first == 0xAC {
            imp = raw.count >= 10 ? Double(UInt16(raw[9]) | UInt16(raw[8]) << 8) : 0
        } else {
            imp = raw.count >= 7 ? Double(UInt16(raw[5]) | UInt16(raw[6]) << 8) : 0
        }
        return BodyAlgorithm.measure(weight: kg, impedance: (100...3000).contains(imp) ? imp : 0, member: member)
    }
}

@MainActor enum BodyAlgorithm {
    static func measure(weight: Double, impedance: Double, member: FamilyMember) -> BodyMeasurement {
        let weight = min(max(weight, 2), 300)
        let heightM = min(max(member.height, 100), 230) / 100
        let bmi = weight / (heightM * heightM)
        let sexOffset = member.sex == .male ? -10.8 : 0.0
        let fallback = 1.20 * bmi + 0.23 * Double(member.age) + sexOffset - 5.4
        let bia = member.sex == .male ? 0.18 * bmi + 0.012 * Double(member.age) + 0.018 * impedance - 3.2 : 0.26 * bmi + 0.011 * Double(member.age) + 0.020 * impedance - 2.5
        let fat = min(max(impedance > 0 ? bia : fallback, 5), 55)
        let water = min(max(69.7 - fat * 0.55, 35), 75)
        let bone = min(max(weight * (member.sex == .male ? 0.047 : 0.040), 1.5), 5.5)
        let protein = min(max(16.0 + (water - 50) * 0.12, 10), 24)
        let muscle = max(weight * (1 - fat / 100) - bone, 0)
        return BodyMeasurement(id: UUID(), date: .now, weight: weight, impedance: impedance, bmi: bmi, bodyFat: fat, muscle: muscle, water: water, protein: protein, boneMass: bone, memberID: member.id, memberName: member.name)
    }
}


