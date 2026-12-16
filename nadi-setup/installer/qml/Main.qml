pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Veyra.UI

Window {
    id: root

    width: 600
    height: 600
    minimumWidth: 460
    minimumHeight: 420
    visible: true
    color: Theme.surface
    title: Installer.trBi("Install Nadi OS", "安装 Nadi OS")

    property int step: 0 // 0=welcome, 1=disk, 2=confirm, 3=installing/complete
    property bool confirmErase: false
    property bool showLogs: false

    Component.onCompleted: {
        Theme.darkMode = true;
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Tokens.spaceExtraLarge
        spacing: Tokens.spaceLarge

        // Top step header
        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceMedium

            VeyraIcon {
                text: "deployed_code"
                color: Theme.primary
                font.pointSize: Tokens.pointIconLarge
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                VeyraText {
                    text: Installer.trBi("Install Nadi OS", "安装 Nadi OS")
                    font.pointSize: Tokens.pointTitleMedium
                    font.weight: Font.DemiBold
                    color: Theme.ink
                }

                VeyraText {
                    text: Installer.trBi(
                        "UEFI (systemd-boot) · Btrfs (zstd) · Offline Installation",
                        "纯 UEFI (systemd-boot) · Btrfs (zstd 压缩子卷) · 离线完整安装"
                    )
                    font.pointSize: Tokens.pointLabelSmall
                    color: Theme.inkMuted
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                }
            }

            VeyraSelect {
                enabled: !Installer.installing && !Installer.installFinished
                model: [
                    { label: "简体中文", value: true },
                    { label: "English", value: false }
                ]
                currentValue: Installer.chinese
                onSelected: value => {
                    Installer.chinese = Boolean(value);
                }
            }
        }

        // Step 0: Welcome
        ColumnLayout {
            visible: root.step === 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Tokens.spaceLarge

            SectionCard {
                title: Installer.trBi("Welcome to Nadi OS", "欢迎安装 Nadi OS")
                subtitle: Installer.trBi(
                    "This guided installer installs Nadi OS onto your disk. Personal account, Wi-Fi, timezone, and appearance preferences will be configured smoothly during first boot (OOBE).",
                    "本向导将系统安装到目标磁盘；个人账户、密码、网络、时区与桌面外观会在安装完成后首次开机（OOBE）中引导设置。"
                )

                SettingRow {
                    icon: Installer.uefiSupported ? "verified" : "error"
                    title: Installer.trBi("Boot Firmware", "启动固件环境")
                    description: Installer.uefiSupported
                        ? Installer.trBi("UEFI mode detected (systemd-boot ready).", "已检测到 UEFI 模式（支持 systemd-boot 引导）。")
                        : Installer.trBi("Legacy BIOS detected. Nadi OS requires UEFI mode.", "当前为传统 BIOS 模式，Nadi OS 安装器需要 UEFI 启动环境。")
                    badgeText: Installer.uefiSupported ? "UEFI" : "BIOS"
                    badgeTone: Installer.uefiSupported ? "success" : "error"
                }

                SettingRow {
                    icon: "memory"
                    title: Installer.trBi("Detected Graphics", "检测到的显卡")
                    description: Installer.gpuSummary
                }

                SettingRow {
                    icon: "offline_pin"
                    title: Installer.trBi("Installation Source", "安装源模式")
                    description: Installer.trBi(
                        "Full offline image bundle ready — no internet connection required.",
                        "离线完整镜像已就绪，无需联网即可完成全部系统组件安装。"
                    )
                    badgeText: Installer.trBi("Offline", "离线完整")
                    badgeTone: "primary"
                }
            }

            Item { Layout.fillHeight: true }
        }

        // Step 1: Select Disk / Partitions
        ColumnLayout {
            visible: root.step === 1
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Tokens.spaceMedium

            RowLayout {
                Layout.fillWidth: true
                spacing: Tokens.spaceSmall

                VeyraSelect {
                    Layout.fillWidth: true
                    model: [
                        { label: Installer.trBi("Whole Disk (Clean Install)", "整块磁盘安装"), value: "whole-disk" },
                        { label: Installer.trBi("Existing Partitions (Dual-Boot)", "指定现有分区（双系统）"), value: "partitions" }
                    ]
                    currentValue: Installer.installMode
                    onSelected: value => {
                        Installer.installMode = String(value);
                    }
                }

                VeyraButton {
                    text: Installer.trBi("Refresh", "刷新")
                    icon: "refresh"
                    variant: "outlined"
                    onClicked: Installer.refreshDisks()
                }
            }

            VeyraText {
                text: Installer.installMode === "partitions"
                    ? Installer.trBi(
                        "Dual-boot partition mode: ONLY the selected EFI and Root partitions will be formatted. Partition tables and other OS partitions remain untouched.",
                        "双系统安全分区模式：仅格式化下方指定的两个分区，绝不修改磁盘分区表或其他系统（Arch/Windows）分区。"
                    )
                    : Installer.trBi(
                        "Choose Target Disk (All data on the selected disk will be erased)",
                        "选择目标磁盘（所选整块磁盘上的现有数据将被清空）"
                    )
                font.pointSize: Tokens.pointLabelSmall
                color: Theme.inkMuted
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
            }

            ScrollView {
                id: diskScroll
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: availableWidth
                clip: true

                ColumnLayout {
                    width: diskScroll.availableWidth
                    spacing: 4

                    Repeater {
                        model: Installer.installMode === "whole-disk" ? Installer.disks : []

                        delegate: ConnectedCard {
                            required property var modelData
                            required property int index

                            Layout.fillWidth: true
                            implicitHeight: 68
                            first: index === 0
                            last: index === Installer.disks.length - 1
                            selected: Installer.selectedDisk === modelData.path
                            onClicked: Installer.selectedDisk = modelData.path

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: Tokens.spaceLarge
                                anchors.rightMargin: Tokens.spaceLarge
                                spacing: Tokens.spaceMedium

                                VeyraIcon {
                                    text: "hard_drive"
                                    color: Installer.selectedDisk === modelData.path ? Theme.primary : Theme.inkMuted
                                    font.pointSize: Tokens.pointIconMedium
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2

                                    VeyraText {
                                        text: `${modelData.model} (${modelData.path})`
                                        font.pointSize: Tokens.pointBodyMedium
                                        font.weight: Font.Medium
                                        color: Theme.ink
                                    }

                                    VeyraText {
                                        text: `${modelData.sizeDisplay} · ${modelData.transport}`
                                        font.pointSize: Tokens.pointLabelSmall
                                        color: Theme.inkMuted
                                    }
                                }

                                VeyraBadge {
                                    visible: Installer.selectedDisk === modelData.path
                                    text: Installer.trBi("Selected", "已选")
                                    tone: "primary"
                                }
                            }
                        }
                    }

                    SectionCard {
                        visible: Installer.installMode === "whole-disk" && Installer.disks.length === 0
                        title: Installer.trBi("No eligible target disk found", "未找到可用的目标磁盘")
                        subtitle: Installer.trBi(
                            "Ensure a non-readonly disk (>= 8 GiB) is attached and click Refresh.",
                            "请确认已接入容量不小于 8 GiB 的可写磁盘后点击刷新。"
                        )
                    }

                    VeyraText {
                        visible: Installer.installMode === "partitions"
                        text: Installer.trBi("1. Nadi EFI Partition (256 MiB – 4 GiB, formatted as FAT32 /boot)", "1. Nadi 独立 EFI 分区（256 MiB – 4 GiB，将格式化为 FAT32）")
                        font.pointSize: Tokens.pointLabelMedium
                        font.weight: Font.DemiBold
                        color: Theme.ink
                        Layout.fillWidth: true
                        Layout.topMargin: 2
                    }

                    Repeater {
                        model: Installer.installMode === "partitions" ? Installer.espPartitions : []

                        delegate: ConnectedCard {
                            required property var modelData
                            required property int index

                            Layout.fillWidth: true
                            implicitHeight: 64
                            first: index === 0
                            last: index === Installer.espPartitions.length - 1
                            enabled: modelData.path !== Installer.selectedRootPartition
                            selected: Installer.selectedEspPartition === modelData.path
                            onClicked: Installer.selectedEspPartition = modelData.path

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: Tokens.spaceLarge
                                anchors.rightMargin: Tokens.spaceLarge
                                spacing: Tokens.spaceMedium

                                VeyraIcon {
                                    text: "sd_card"
                                    color: Installer.selectedEspPartition === modelData.path ? Theme.primary : Theme.inkMuted
                                    font.pointSize: Tokens.pointIconMedium
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2

                                    VeyraText {
                                        text: modelData.path
                                        font.pointSize: Tokens.pointBodyMedium
                                        font.weight: Font.Medium
                                        color: Theme.ink
                                    }

                                    VeyraText {
                                        text: `${modelData.diskModel} · ${modelData.sizeDisplay}`
                                            + (modelData.label.length > 0 ? ` · ${modelData.label}` : "")
                                        font.pointSize: Tokens.pointLabelSmall
                                        color: Theme.inkMuted
                                    }
                                }

                                VeyraBadge {
                                    text: modelData.isEmpty
                                        ? Installer.trBi("Unformatted", "未格式化")
                                        : modelData.fstype.toUpperCase()
                                    tone: modelData.isEmpty || modelData.label === "NADIEFI" ? "success" : "warning"
                                }

                                VeyraBadge {
                                    visible: Installer.selectedEspPartition === modelData.path
                                    text: Installer.trBi("EFI", "已选 EFI")
                                    tone: "primary"
                                }
                            }
                        }
                    }

                    SectionCard {
                        visible: Installer.installMode === "partitions" && Installer.espPartitions.length === 0
                        title: Installer.trBi("No unmounted 256 MiB – 4 GiB EFI partition found", "未找到未挂载的 256 MiB – 4 GiB EFI 分区")
                        subtitle: Installer.trBi(
                            "Create a separate 1 GiB partition for Nadi OS first so your existing Arch/Windows ESP stays untouched.",
                            "请先在磁盘空白处划分一个 1 GiB 独立分区作为 Nadi EFI，避免影响现有系统的引导分区。"
                        )
                    }

                    VeyraText {
                        visible: Installer.installMode === "partitions"
                        text: Installer.trBi("2. Nadi Root Partition (>= 12 GiB, formatted as Btrfs)", "2. Nadi 系统根分区（>= 12 GiB，将格式化为 Btrfs 子卷）")
                        font.pointSize: Tokens.pointLabelMedium
                        font.weight: Font.DemiBold
                        color: Theme.ink
                        Layout.fillWidth: true
                        Layout.topMargin: Tokens.spaceSmall
                    }

                    Repeater {
                        model: Installer.installMode === "partitions" ? Installer.rootPartitions : []

                        delegate: ConnectedCard {
                            required property var modelData
                            required property int index

                            Layout.fillWidth: true
                            implicitHeight: 64
                            first: index === 0
                            last: index === Installer.rootPartitions.length - 1
                            enabled: modelData.path !== Installer.selectedEspPartition
                            selected: Installer.selectedRootPartition === modelData.path
                            onClicked: Installer.selectedRootPartition = modelData.path

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: Tokens.spaceLarge
                                anchors.rightMargin: Tokens.spaceLarge
                                spacing: Tokens.spaceMedium

                                VeyraIcon {
                                    text: "storage"
                                    color: Installer.selectedRootPartition === modelData.path ? Theme.primary : Theme.inkMuted
                                    font.pointSize: Tokens.pointIconMedium
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2

                                    VeyraText {
                                        text: modelData.path
                                        font.pointSize: Tokens.pointBodyMedium
                                        font.weight: Font.Medium
                                        color: Theme.ink
                                    }

                                    VeyraText {
                                        text: `${modelData.diskModel} · ${modelData.sizeDisplay}`
                                            + (modelData.label.length > 0 ? ` · ${modelData.label}` : "")
                                        font.pointSize: Tokens.pointLabelSmall
                                        color: Theme.inkMuted
                                    }
                                }

                                VeyraBadge {
                                    text: modelData.isEmpty
                                        ? Installer.trBi("Unformatted", "未格式化")
                                        : modelData.fstype.toUpperCase()
                                    tone: modelData.isEmpty || modelData.label === "NADI_ROOT" ? "success" : "warning"
                                }

                                VeyraBadge {
                                    visible: Installer.selectedRootPartition === modelData.path
                                    text: Installer.trBi("Root", "已选根分区")
                                    tone: "primary"
                                }
                            }
                        }
                    }

                    SectionCard {
                        visible: Installer.installMode === "partitions" && Installer.rootPartitions.length === 0
                        title: Installer.trBi("No unmounted >= 12 GiB root partition found", "未找到未挂载的 >= 12 GiB 根分区")
                        subtitle: Installer.trBi(
                            "Create an unmounted partition (>= 12 GiB; 200 GiB recommended) and click Refresh.",
                            "请先划出独立空白分区（>= 12 GiB，推荐 200 GiB）后点击刷新。"
                        )
                    }
                }
            }
        }

        // Step 2: Confirm Layout & Drivers
        ColumnLayout {
            visible: root.step === 2
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Tokens.spaceMedium

            ScrollView {
                id: confirmScroll
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: availableWidth
                clip: true

                SectionCard {
                    width: confirmScroll.availableWidth
                    title: Installer.trBi("Installation Plan", "安装方案确认")
                    subtitle: Installer.installMode === "partitions"
                        ? Installer.trBi(
                            `EFI: ${Installer.selectedEspPartition} (FAT32 /boot) · Root: ${Installer.selectedRootPartition} (Btrfs @, @home, @nix, @log)`,
                            `独立 EFI：${Installer.selectedEspPartition}（FAT32 /boot）· 系统根分区：${Installer.selectedRootPartition}（Btrfs @、@home、@nix、@log）`
                        )
                        : Installer.trBi(
                            `Target disk: ${Installer.selectedDisk} — GPT · 1 GiB FAT32 ESP (/boot) · Btrfs zstd (@, @home, @nix, @log)`,
                            `目标磁盘：${Installer.selectedDisk} — GPT · 1 GiB FAT32 ESP (/boot) · Btrfs zstd（@、@home、@nix、@log）`
                        )

                    SettingRow {
                        visible: Installer.nvidiaDetected
                        icon: "developer_board"
                        title: Installer.trBi("NVIDIA Proprietary Driver", "启用 NVIDIA 驱动配置")
                        description: Installer.trBi(
                            "Auto-detected NVIDIA GPU. Enabling proprietary KMS modules requires online rebuild after install if not pre-cached.",
                            "检测到 NVIDIA 显卡；如选择启用闭源/Open 内核模块，若离线镜像未缓存对应驱动，建议联网后再切换。"
                        )

                        VeyraSwitch {
                            checked: Installer.nvidiaEnable
                            onToggled: checked => { Installer.nvidiaEnable = checked; }
                        }
                    }

                    SettingRow {
                        icon: "tune"
                        title: Installer.trBi("Write UEFI Boot Entry (NVRAM)", "写入主板 UEFI 启动项 (NVRAM)")
                        description: Installer.touchEfiVars
                            ? Installer.trBi(
                                "Registers systemd-boot directly in motherboard UEFI BootOrder.",
                                "在主板 UEFI NVRAM 中直接注册 Linux Boot Manager 启动项。"
                            )
                            : Installer.trBi(
                                "Disabled for safe dual-boot: existing GRUB/Windows BootOrder stays untouched; chainload systemd-boot from Arch GRUB.",
                                "已关闭以保护双系统：不修改主板启动顺序与 NVRAM，安装后从现有 Arch GRUB 链式引导 Nadi。"
                            )

                        VeyraSwitch {
                            checked: Installer.touchEfiVars
                            onToggled: checked => { Installer.touchEfiVars = checked; }
                        }
                    }

                    SettingRow {
                        icon: "warning"
                        title: Installer.installMode === "partitions"
                            ? Installer.trBi("Confirm Format Selected Partitions", "确认仅格式化所选两个分区")
                            : Installer.trBi("Confirm Disk Format", "确认格式化整块磁盘")
                        description: Installer.installMode === "partitions"
                            ? Installer.trBi(
                                `Only ${Installer.selectedEspPartition} and ${Installer.selectedRootPartition} will be formatted. Other partitions and disks remain untouched.`,
                                `仅清除并格式化 ${Installer.selectedEspPartition} 与 ${Installer.selectedRootPartition}；其余分区与磁盘完全不动。`
                            )
                            : Installer.trBi(
                                `All partitions and data on ${Installer.selectedDisk} will be permanently erased.`,
                                `${Installer.selectedDisk} 上的全部分区和现有数据将被永久清除。`
                            )
                        badgeText: Installer.trBi("Destructive", "不可恢复")
                        badgeTone: "error"

                        VeyraSwitch {
                            checked: root.confirmErase
                            onToggled: checked => { root.confirmErase = checked; }
                        }
                    }
                }
            }
        }

        // Step 3: Installing / Complete
        ColumnLayout {
            visible: root.step === 3
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Tokens.spaceMedium

            SectionCard {
                title: Installer.installFinished
                    ? (Installer.installSuccess
                        ? Installer.trBi("Nadi OS Installed", "Nadi OS 安装成功")
                        : Installer.trBi("Installation Error", "安装遇到错误"))
                    : Installer.trBi("Installing Nadi OS...", "正在安装 Nadi OS...")
                subtitle: Installer.installFinished && Installer.installSuccess
                    ? Installer.trBi(
                        "Remove the installation USB/ISO media and reboot to launch the first-boot setup wizard (OOBE).",
                        "请拔出安装介质并点击下方重启按钮，重启后将自动进入首次开机设置（OOBE）。"
                    )
                    : Installer.statusText

                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: 10
                    radius: Tokens.radiusFull
                    color: Theme.surfaceHighest

                    Rectangle {
                        width: parent.width * (Installer.progress / 100.0)
                        height: parent.height
                        radius: parent.radius
                        color: Installer.installFinished && !Installer.installSuccess ? Theme.error : Theme.primary

                        Behavior on width {
                            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true

                    VeyraText {
                        text: `${Installer.progress}%`
                        font.pointSize: Tokens.pointLabelMedium
                        font.weight: Font.DemiBold
                        color: Theme.ink
                        Layout.fillWidth: true
                    }

                    VeyraButton {
                        text: root.showLogs
                            ? Installer.trBi("Hide Logs", "收起日志")
                            : Installer.trBi("Show Logs", "查看日志")
                        variant: "text"
                        onClicked: root.showLogs = !root.showLogs
                    }
                }

                VeyraText {
                    visible: Installer.errorMessage.length > 0
                    text: Installer.errorMessage
                    color: Theme.error
                    font.pointSize: Tokens.pointBodySmall
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                }
            }

            StyledRect {
                visible: root.showLogs
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: Theme.surfaceLowest
                radius: Tokens.radiusMedium
                border.width: 1
                border.color: Theme.outlineVariant

                ScrollView {
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceSmall
                    clip: true

                    TextArea {
                        readOnly: true
                        text: Installer.logs
                        color: Theme.inkMuted
                        font.family: Tokens.fontMono
                        font.pointSize: 10
                        background: null
                        wrapMode: Text.WrapAnywhere
                    }
                }
            }

            SectionCard {
                visible: Installer.installFinished && Installer.installSuccess && !Installer.touchEfiVars && Installer.installedEspUuid.length > 0 && !root.showLogs
                title: Installer.trBi("Arch GRUB Chainload Entry (/etc/grub.d/40_custom)", "Arch GRUB 链式引导配置（/etc/grub.d/40_custom）")
                subtitle: Installer.trBi(
                    `NADIEFI UUID: ${Installer.installedEspUuid}`,
                    `NADIEFI 分区 UUID：${Installer.installedEspUuid}（添加到 Arch GRUB 后运行 grub-mkconfig 即可）`
                )

                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: 112
                    color: Theme.surfaceLowest
                    radius: Tokens.radiusSmall
                    border.width: 1
                    border.color: Theme.outlineVariant

                    TextArea {
                        anchors.fill: parent
                        anchors.margins: Tokens.spaceSmall
                        readOnly: true
                        selectByMouse: true
                        background: null
                        color: Theme.inkMuted
                        font.family: Tokens.fontMono
                        font.pointSize: 9
                        text: `menuentry "Nadi OS (systemd-boot)" --class os {\n    insmod part_gpt\n    insmod fat\n    search --no-floppy --fs-uuid --set=root ${Installer.installedEspUuid}\n    chainloader /EFI/systemd/systemd-bootx64.efi\n}`
                    }
                }
            }

            Item {
                visible: !root.showLogs && !(Installer.installFinished && Installer.installSuccess && !Installer.touchEfiVars && Installer.installedEspUuid.length > 0)
                Layout.fillHeight: true
            }
        }

        // Bottom navigation bar
        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceMedium

            VeyraButton {
                visible: root.step === 0
                text: Installer.trBi("Try Live Desktop", "先试用桌面")
                variant: "outlined"
                onClicked: Qt.quit()
            }

            VeyraButton {
                visible: root.step === 1 || root.step === 2 || (root.step === 3 && Installer.installFinished && !Installer.installSuccess)
                text: Installer.trBi("Back", "上一步")
                variant: "outlined"
                onClicked: {
                    if (root.step === 3)
                        root.step = 2;
                    else
                        root.step -= 1;
                }
            }

            Item { Layout.fillWidth: true }

            VeyraButton {
                visible: root.step === 0
                enabled: Installer.uefiSupported
                text: Installer.trBi("Start Installation", "开始安装")
                variant: "filled"
                onClicked: root.step = 1
            }

            VeyraButton {
                visible: root.step === 1
                enabled: Installer.targetReady
                text: Installer.trBi("Continue", "下一步")
                variant: "filled"
                onClicked: {
                    root.confirmErase = false;
                    root.step = 2;
                }
            }

            VeyraButton {
                visible: root.step === 2
                enabled: root.confirmErase && Installer.targetReady
                text: Installer.trBi("Install Now", "立即安装")
                variant: "filled"
                onClicked: {
                    root.step = 3;
                    Installer.startInstall();
                }
            }

            VeyraButton {
                visible: root.step === 3 && Installer.installFinished && Installer.installSuccess
                text: Installer.trBi("Reboot Now", "立即重启")
                icon: "restart_alt"
                variant: "filled"
                onClicked: Installer.rebootNow()
            }
        }
    }
}
