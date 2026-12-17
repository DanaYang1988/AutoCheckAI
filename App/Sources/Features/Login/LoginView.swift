import SwiftUI
import SwiftData

/// 登录页（阶段一：本地模拟登录——工号 + 角色，不接真实鉴权）。
/// 登录成功后关闭登录门，进入工作台。
struct LoginView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext

    @State private var username = ""
    @State private var roleRaw = "operator"

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "car.side")
                .font(.system(size: 64))
                .foregroundStyle(.tint)

            Text("login.title")
                .font(.largeTitle.bold())
            Text("login.subtitle")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            VStack(spacing: 16) {
                TextField("login.username.placeholder", text: $username)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Picker("login.role", selection: $roleRaw) {
                    Text("login.role.operator").tag("operator")
                    Text("login.role.inspector").tag("inspector")
                }
                .pickerStyle(.segmented)
            }
            .padding(.horizontal, 40)

            Button {
                login()
            } label: {
                Text("login.button")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .disabled(username.trimmingCharacters(in: .whitespaces).isEmpty)
            .padding(.horizontal, 40)

            Spacer()
            Spacer()
        }
        .padding()
    }

    private func login() {
        let name = username.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        // 本地模拟登录：登记用户并落库（同一工号重复登录不重复插入）
        let existing = try? modelContext.fetch(FetchDescriptor<UserEntity>(
            predicate: #Predicate { $0.username == name }
        ))
        if existing?.isEmpty ?? true {
            modelContext.insert(UserEntity(username: name, displayName: name, roleRaw: roleRaw))
            try? modelContext.save()
        }
        appState.loggedInUsername = name
    }
}
