pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Controls
import Veyra.UI

Window {
    id: root

    visible: true
    visibility: Window.FullScreen
    flags: Qt.FramelessWindowHint
    color: "#11111b"
    title: Oobe.osName + " — " + Oobe.trBi("First-Boot Setup", "首次启动设置")

    property int step: 0 // 0=welcome, 1=network+timezone, 2=account, 3=appearance, 4=applying
    property string selectedTimezone: "Asia/Shanghai"
    property string selectedWifiSsid: ""
    property string wifiPassword: ""
    property string fullName: ""
    property string username: ""
    property string password: ""
    property string confirmPassword: ""
    property string hostname: "nadi"
    property string accountError: ""

    property string colorScheme: "dark"
    property string accentColor: "#f38ba8"
    property bool dynamicWallpaper: false
    property real displayScale: Oobe.recommendedScale
    property string greeterMode: "session-lock"
    property bool flatpakEnable: true
    property bool xwaylandEnable: false

    Component.onCompleted: {
        Theme.darkMode = true;
    }

    onColorSchemeChanged: Theme.darkMode = (colorScheme !== "light")
    onAccentColorChanged: Theme.accentColor = accentColor

    Connections {
        target: Oobe

        function onApplySucceeded(): void {
            dissolveAnim.start();
        }
    }

    SequentialAnimation {
        id: dissolveAnim

        ParallelAnimation {
            NumberAnimation {
                target: setupCard
                property: "opacity"
                to: 0.0
                duration: 200
                easing.type: Easing.OutCubic
            }
            NumberAnimation {
                target: setupCard
                property: "scale"
                to: 0.94
                duration: 200
                easing.type: Easing.OutCubic
            }
        }
        ScriptAction {
            script: Oobe.completeHandoff()
        }
    }

    // Backdrop matching Veyra-Greeter zero-black-screen handoff
    Item {
        id: backdrop

        anchors.fill: parent

        Image {
            id: wallpaperImage

            anchors.fill: parent
            source: Oobe.wallpaperPath.length > 0 ? ("file://" + Oobe.wallpaperPath) : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: false
            smooth: true
            visible: status === Image.Ready
        }

        MultiEffect {
            anchors.fill: parent
            source: wallpaperImage
            visible: wallpaperImage.visible
            blurEnabled: true
            blurMax: 48
            blur: 0.85
            autoPaddingEnabled: false
        }

        Rectangle {
            anchors.fill: parent
            color: Oobe.handoffPending ? "#26090910" : (root.colorScheme === "light" ? "#88fff8f8" : "#7811111b")

            Behavior on color {
                VeyraColorAnim {}
            }
        }
    }

    // Main centered setup card
    StyledRect {
        id: setupCard

        anchors.centerIn: parent
        width: Math.min(parent.width - 80, 760)
        height: Math.min(parent.height - 80, 620)
        radius: Tokens.radiusExtraLarge
        color: Theme.withAlpha(Theme.surface, 0.94)
        border.width: 1
        border.color: Theme.withAlpha(Theme.outlineVariant, 0.8)

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Tokens.spaceExtraLarge
            spacing: Tokens.spaceLarge

            // Header
            RowLayout {
                Layout.fillWidth: true
                spacing: Tokens.spaceMedium

                VeyraIcon {
                    text: "auto_awesome"
                    color: Theme.primary
                    font.pointSize: Tokens.pointIconLarge
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    VeyraText {
                        text: Oobe.osName
                        font.pointSize: Tokens.pointTitleMedium
                        font.weight: Font.DemiBold
                        color: Theme.ink
                    }

                    VeyraText {
                        text: Oobe.trBi(
                            `Step ${root.step + 1} of 5`,
                            `第 ${root.step + 1} / 5 步`
                        )
                        font.pointSize: Tokens.pointLabelSmall
                        color: Theme.inkMuted
                    }
                }
            }

            // Step 0: Welcome & Language
            ColumnLayout {
                visible: root.step === 0
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: Tokens.spaceLarge

                SectionCard {
                    title: Oobe.trBi("Welcome to Nadi OS", "欢迎来到 Nadi OS")
                    subtitle: Oobe.trBi(
                        "Let's finish personalizing your computer with language, account, and Veyra Desktop preferences.",
                        "只需几步完成语言、网络、个人账户与桌面偏好设置，随后即可直接进入您的桌面。"
                    )

                    SettingRow {
                        icon: "translate"
                        title: Oobe.trBi("System Language", "系统显示语言")
                        description: Oobe.trBi(
                            "Applies immediately across the desktop shell, apps, and locale defaults.",
                            "同时应用于桌面外壳、内置应用及系统默认区域设置。"
                        )

                        VeyraSelect {
                            model: [
                                { label: "简体中文", value: true },
                                { label: "English", value: false }
                            ]
                            currentValue: Oobe.chinese
                            onSelected: value => {
                                Oobe.chinese = Boolean(value);
                            }
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }

            // Step 1: Network & Timezone
            ScrollView {
                id: step1Scroll
                visible: root.step === 1
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: availableWidth
                clip: true

                ColumnLayout {
                    width: step1Scroll.availableWidth
                    spacing: Tokens.spaceMedium

                    SectionCard {
                        title: Oobe.trBi("Network (Optional)", "网络连接（可选）")
                        subtitle: Oobe.activeNetwork.length > 0
                            ? Oobe.trBi(`Connected: ${Oobe.activeNetwork}`, `已连接：${Oobe.activeNetwork}`)
                            : Oobe.trBi("You can connect to Wi-Fi now or skip and set it up later.", "您可以现在连接无线网络，也可以直接跳过。")

                        RowLayout {
                            Layout.fillWidth: true

                            VeyraText {
                                text: Oobe.networkMessage
                                visible: Oobe.networkMessage.length > 0
                                color: Theme.inkMuted
                                font.pointSize: Tokens.pointLabelSmall
                                Layout.fillWidth: true
                            }

                            Item {
                                visible: Oobe.networkMessage.length === 0
                                Layout.fillWidth: true
                            }

                            VeyraButton {
                                text: Oobe.networkBusy
                                    ? Oobe.trBi("Scanning...", "扫描中...")
                                    : Oobe.trBi("Scan Wi-Fi", "扫描 Wi-Fi")
                                icon: "wifi_find"
                                variant: "outlined"
                                enabled: !Oobe.networkBusy
                                onClicked: Oobe.scanWifi()
                            }
                        }

                        Flow {
                            Layout.fillWidth: true
                            spacing: Tokens.spaceSmall
                            visible: Oobe.wifiNetworks.length > 0

                            Repeater {
                                model: Oobe.wifiNetworks

                                delegate: VeyraButton {
                                    required property var modelData
                                    text: `${modelData.ssid} (${modelData.signal}%)`
                                    variant: root.selectedWifiSsid === modelData.ssid ? "filled" : "tonal"
                                    onClicked: root.selectedWifiSsid = modelData.ssid
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            visible: root.selectedWifiSsid.length > 0
                            spacing: Tokens.spaceSmall

                            VeyraTextField {
                                Layout.fillWidth: true
                                placeholderText: Oobe.trBi(`Password for ${root.selectedWifiSsid}`, `输入 ${root.selectedWifiSsid} 的密码`)
                                text: root.wifiPassword
                                onCommitted: value => { root.wifiPassword = value; }
                            }

                            VeyraButton {
                                text: Oobe.trBi("Connect", "连接")
                                variant: "filled"
                                enabled: !Oobe.networkBusy
                                onClicked: Oobe.connectWifi(root.selectedWifiSsid, root.wifiPassword)
                            }
                        }
                    }

                    SectionCard {
                        title: Oobe.trBi("Timezone", "系统时区")

                        VeyraSelect {
                            Layout.fillWidth: true
                            model: Oobe.timezones.map(tz => ({
                                label: Oobe.chinese ? tz.labelZh : tz.labelEn,
                                value: tz.id
                            }))
                            currentValue: root.selectedTimezone
                            onSelected: value => {
                                root.selectedTimezone = String(value);
                            }
                        }
                    }
                }
            }

            // Step 2: Account & Hostname
            ScrollView {
                id: step2Scroll
                visible: root.step === 2
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: availableWidth
                clip: true

                ColumnLayout {
                    width: step2Scroll.availableWidth
                    spacing: Tokens.spaceMedium

                    SectionCard {
                        title: Oobe.trBi("Create Your Account", "创建您的个人账户")
                        subtitle: Oobe.trBi(
                            "This administrator account belongs to wheel, kvm, video, and networkmanager groups.",
                            "此账户将自动拥有管理员权限（wheel、kvm、video、networkmanager）。"
                        )

                        SettingRow {
                            icon: "badge"
                            title: Oobe.trBi("Display Name", "显示名称")

                            VeyraTextField {
                                id: fullNameField
                                placeholderText: Oobe.trBi("Optional display name", "可选，如 Alex")
                                text: root.fullName
                                onCommitted: value => { root.fullName = value; }
                            }
                        }

                        SettingRow {
                            icon: "person"
                            title: Oobe.trBi("Username", "用户名")

                            VeyraTextField {
                                id: usernameField
                                placeholderText: "alex"
                                monospace: true
                                text: root.username
                                onCommitted: value => {
                                    root.username = value;
                                    root.accountError = "";
                                }
                            }
                        }

                        SettingRow {
                            icon: "lock"
                            title: Oobe.trBi("Password", "登录密码")

                            StyledRect {
                                width: 240
                                height: 38
                                radius: Tokens.radiusSmall
                                color: Theme.surfaceLowest
                                border.width: passInput.activeFocus ? 2 : 1
                                border.color: passInput.activeFocus ? Theme.primary : Theme.outlineVariant

                                TextInput {
                                    id: passInput
                                    anchors.fill: parent
                                    anchors.leftMargin: Tokens.spaceMedium
                                    anchors.rightMargin: Tokens.spaceMedium
                                    verticalAlignment: TextInput.AlignVCenter
                                    echoMode: TextInput.Password
                                    activeFocusOnTab: true
                                    color: Theme.ink
                                    font.family: Tokens.fontSans
                                    font.pointSize: Tokens.pointBodySmall
                                    text: root.password
                                    onTextChanged: {
                                        root.password = text;
                                        root.accountError = "";
                                    }
                                }
                            }
                        }

                        SettingRow {
                            icon: "lock_reset"
                            title: Oobe.trBi("Confirm Password", "确认密码")

                            StyledRect {
                                width: 240
                                height: 38
                                radius: Tokens.radiusSmall
                                color: Theme.surfaceLowest
                                border.width: confirmInput.activeFocus ? 2 : 1
                                border.color: confirmInput.activeFocus ? Theme.primary : Theme.outlineVariant

                                TextInput {
                                    id: confirmInput
                                    anchors.fill: parent
                                    anchors.leftMargin: Tokens.spaceMedium
                                    anchors.rightMargin: Tokens.spaceMedium
                                    verticalAlignment: TextInput.AlignVCenter
                                    echoMode: TextInput.Password
                                    activeFocusOnTab: true
                                    color: Theme.ink
                                    font.family: Tokens.fontSans
                                    font.pointSize: Tokens.pointBodySmall
                                    text: root.confirmPassword
                                    onTextChanged: {
                                        root.confirmPassword = text;
                                        root.accountError = "";
                                    }
                                }
                            }
                        }

                        SettingRow {
                            icon: "computer"
                            title: Oobe.trBi("Device Hostname", "设备名称")

                            VeyraTextField {
                                id: hostnameField
                                placeholderText: "nadi"
                                monospace: true
                                text: root.hostname
                                onCommitted: value => {
                                    root.hostname = value;
                                    root.accountError = "";
                                }
                            }
                        }

                        VeyraText {
                            visible: root.accountError.length > 0
                            text: root.accountError
                            color: Theme.error
                            font.pointSize: Tokens.pointBodySmall
                            wrapMode: Text.WordWrap
                            Layout.fillWidth: true
                        }
                    }
                }
            }

            // Step 3: Appearance & Ecosystem
            ScrollView {
                id: step3Scroll
                visible: root.step === 3
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: availableWidth
                clip: true

                ColumnLayout {
                    width: step3Scroll.availableWidth
                    spacing: Tokens.spaceMedium

                    SectionCard {
                        title: Oobe.trBi("Appearance & Display", "外观与显示")

                        SettingRow {
                            icon: "contrast"
                            title: Oobe.trBi("Theme Mode", "深浅色模式")

                            VeyraSelect {
                                model: [
                                    { label: Oobe.trBi("Dark", "深色"), value: "dark" },
                                    { label: Oobe.trBi("Light", "浅色"), value: "light" }
                                ]
                                currentValue: root.colorScheme
                                onSelected: value => { root.colorScheme = String(value); }
                            }
                        }

                        SettingRow {
                            icon: "palette"
                            title: Oobe.trBi("Monet Accent Color", "莫奈主题强调色")

                            VeyraSelect {
                                model: [
                                    { label: Oobe.trBi("Sakura", "樱粉"), value: "#f38ba8" },
                                    { label: Oobe.trBi("Cobalt", "钴蓝"), value: "#89b4fa" },
                                    { label: Oobe.trBi("Mint", "薄荷绿"), value: "#a6e3a1" },
                                    { label: Oobe.trBi("Lavender", "薰衣草"), value: "#cba6f7" }
                                ]
                                currentValue: root.accentColor
                                onSelected: value => { root.accentColor = String(value); }
                            }
                        }

                        SettingRow {
                            icon: "wallpaper"
                            title: Oobe.trBi("Dynamic Wallpaper Colors", "跟随壁纸动态取色")

                            VeyraSwitch {
                                checked: root.dynamicWallpaper
                                onToggled: checked => { root.dynamicWallpaper = checked; }
                            }
                        }

                        SettingRow {
                            icon: "aspect_ratio"
                            title: Oobe.trBi("Display Scale", "默认屏幕缩放")

                            VeyraSelect {
                                model: [
                                    { label: "100%" + (Math.abs(Oobe.recommendedScale - 1.0) < 0.01 ? Oobe.trBi(" (Recommended)", " (推荐)") : ""), value: 1.0 },
                                    { label: "125%" + (Math.abs(Oobe.recommendedScale - 1.25) < 0.01 ? Oobe.trBi(" (Recommended)", " (推荐)") : ""), value: 1.25 },
                                    { label: "150%" + (Math.abs(Oobe.recommendedScale - 1.5) < 0.01 ? Oobe.trBi(" (Recommended)", " (推荐)") : ""), value: 1.5 },
                                    { label: "175%" + (Math.abs(Oobe.recommendedScale - 1.75) < 0.01 ? Oobe.trBi(" (Recommended)", " (推荐)") : ""), value: 1.75 },
                                    { label: "200%" + (Math.abs(Oobe.recommendedScale - 2.0) < 0.01 ? Oobe.trBi(" (Recommended)", " (推荐)") : ""), value: 2.0 }
                                ]
                                currentValue: root.displayScale
                                onSelected: value => {
                                    root.displayScale = Number(value);
                                    Oobe.previewScale(root.displayScale);
                                }
                            }
                        }
                    }

                    SectionCard {
                        title: Oobe.trBi("Ecosystem & Session", "桌面生态与登录方式")

                        SettingRow {
                            icon: "apps"
                            title: Oobe.trBi("Flatpak Support", "启用 Flatpak 图形应用生态")

                            VeyraSwitch {
                                checked: root.flatpakEnable
                                onToggled: checked => { root.flatpakEnable = checked; }
                            }
                        }

                        SettingRow {
                            icon: "window"
                            title: Oobe.trBi("XWayland Compatibility", "启用 XWayland 兼容层")

                            VeyraSwitch {
                                checked: root.xwaylandEnable
                                onToggled: checked => { root.xwaylandEnable = checked; }
                            }
                        }
                    }
                }
            }

            // Step 4: Applying & Handoff
            ColumnLayout {
                visible: root.step === 4
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: Tokens.spaceLarge

                Item { Layout.fillHeight: true }

                SectionCard {
                    title: Oobe.trBi("Configuring Your System...", "正在完成系统配置...")
                    subtitle: Oobe.statusText

                    StyledRect {
                        Layout.fillWidth: true
                        implicitHeight: 10
                        radius: Tokens.radiusFull
                        color: Theme.surfaceHighest

                        Rectangle {
                            width: parent.width * (Oobe.progress / 100.0)
                            height: parent.height
                            radius: parent.radius
                            color: Oobe.errorMessage.length > 0 ? Theme.error : Theme.primary

                            Behavior on width {
                                NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                            }
                        }
                    }

                    VeyraText {
                        visible: Oobe.errorMessage.length > 0
                        text: Oobe.errorMessage
                        color: Theme.error
                        font.pointSize: Tokens.pointBodySmall
                        wrapMode: Text.WordWrap
                        Layout.fillWidth: true
                    }
                }

                Item { Layout.fillHeight: true }
            }

            // Bottom Navigation
            RowLayout {
                Layout.fillWidth: true
                spacing: Tokens.spaceMedium

                VeyraButton {
                    visible: root.step > 0 && (root.step < 4 || Oobe.errorMessage.length > 0)
                    text: Oobe.trBi("Back", "上一步")
                    variant: "outlined"
                    onClicked: {
                        if (root.step === 4)
                            root.step = 3;
                        else
                            root.step -= 1;
                    }
                }

                Item { Layout.fillWidth: true }

                VeyraButton {
                    visible: root.step === 0 || root.step === 1
                    text: Oobe.trBi("Continue", "下一步")
                    variant: "filled"
                    onClicked: root.step += 1
                }

                VeyraButton {
                    visible: root.step === 2
                    text: Oobe.trBi("Continue", "下一步")
                    variant: "filled"
                    onClicked: {
                        root.fullName = fullNameField.currentText;
                        root.username = usernameField.currentText;
                        root.hostname = hostnameField.currentText;
                        const err = Oobe.validateAccount(root.username, root.password, root.confirmPassword, root.hostname);
                        if (err.length > 0) {
                            root.accountError = err;
                            return;
                        }
                        root.accountError = "";
                        root.step = 3;
                    }
                }

                VeyraButton {
                    visible: root.step === 3
                    text: Oobe.trBi("Finish & Enter Desktop", "完成配置并进入桌面")
                    icon: "arrow_forward"
                    variant: "filled"
                    onClicked: {
                        root.step = 4;
                        Oobe.applySetup(
                            root.fullName,
                            root.username,
                            root.password,
                            root.hostname,
                            root.selectedTimezone,
                            root.colorScheme,
                            root.accentColor,
                            root.dynamicWallpaper,
                            root.displayScale,
                            root.greeterMode,
                            root.flatpakEnable,
                            root.xwaylandEnable
                        );
                    }
                }
            }
        }
    }
}
