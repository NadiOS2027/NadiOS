#include "installer_controller.hpp"
#include "setup_common.hpp"

#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>

namespace nadi::setup {

namespace {

QString formatBytes(qint64 bytes) {
    if (bytes <= 0)
        return QStringLiteral("0 B");
    const double gib = static_cast<double>(bytes) / (1024.0 * 1024.0 * 1024.0);
    if (gib >= 1024.0)
        return QStringLiteral("%1 TiB").arg(gib / 1024.0, 0, 'f', 2);
    return QStringLiteral("%1 GiB").arg(gib, 0, 'f', 1);
}

bool hasAnyMountpoint(const QJsonObject& node) {
    const QJsonArray mounts = node.value(QStringLiteral("mountpoints")).toArray();
    for (const QJsonValue& v : mounts) {
        if (!v.isNull() && !v.toString().trimmed().isEmpty())
            return true;
    }
    const QJsonValue single = node.value(QStringLiteral("mountpoint"));
    return !single.isNull() && !single.toString().trimmed().isEmpty();
}

bool containsPathInList(const QVariantList& list, const QString& path) {
    if (path.isEmpty())
        return false;
    for (const QVariant& v : list) {
        if (v.toMap().value(QStringLiteral("path")).toString() == path)
            return true;
    }
    return false;
}

QString pickSafeDefaultPart(const QVariantList& list, const QString& prevSelected, const QString& nadiLabel) {
    if (containsPathInList(list, prevSelected))
        return prevSelected;
    for (const QVariant& v : list) {
        const QVariantMap m = v.toMap();
        if (m.value(QStringLiteral("label")).toString() == nadiLabel)
            return m.value(QStringLiteral("path")).toString();
    }
    for (const QVariant& v : list) {
        const QVariantMap m = v.toMap();
        if (m.value(QStringLiteral("isEmpty")).toBool())
            return m.value(QStringLiteral("path")).toString();
    }
    return {};
}

bool subtreeHasProtectedMount(const QJsonObject& node) {
    const QString fstype = node.value(QStringLiteral("fstype")).toString();
    const QString label = node.value(QStringLiteral("label")).toString();
    if (fstype == QStringLiteral("iso9660") || label == QStringLiteral("NADI_OS_LIVE"))
        return true;

    auto isProtectedMp = [](const QString& mp) {
        return mp == QStringLiteral("/")
            || mp == QStringLiteral("/iso") || mp.startsWith(QStringLiteral("/iso/"))
            || mp == QStringLiteral("/nix") || mp.startsWith(QStringLiteral("/nix/"));
    };

    const QJsonArray mounts = node.value(QStringLiteral("mountpoints")).toArray();
    for (const QJsonValue& v : mounts) {
        if (isProtectedMp(v.toString()))
            return true;
    }
    if (isProtectedMp(node.value(QStringLiteral("mountpoint")).toString()))
        return true;

    const QJsonArray children = node.value(QStringLiteral("children")).toArray();
    for (const QJsonValue& child : children) {
        if (child.isObject() && subtreeHasProtectedMount(child.toObject()))
            return true;
    }
    return false;
}

} // namespace

InstallerController::InstallerController(QObject* parent)
    : QObject(parent)
    , m_osName(readOsName())
    , m_wallpaperPath(resolveBackdropWallpaper())
    , m_chinese(detectSystemChineseLocale())
    , m_uefiSupported(QFileInfo::exists(QStringLiteral("/sys/firmware/efi"))) {
    detectHardware();
    refreshDisks();
}

void InstallerController::setChinese(bool chinese) {
    if (m_chinese == chinese)
        return;
    m_chinese = chinese;
    emit chineseChanged();
    if (!m_statusStage.isEmpty()) {
        m_statusText = translateStage(m_statusStage);
        emit statusTextChanged();
    }
}

void InstallerController::setInstallMode(const QString& mode) {
    const QString normalized = (mode == QStringLiteral("partitions"))
        ? QStringLiteral("partitions")
        : QStringLiteral("whole-disk");
    if (m_installMode == normalized)
        return;
    m_installMode = normalized;
    emit installModeChanged();
    setTouchEfiVars(m_installMode != QStringLiteral("partitions"));
    emit targetReadyChanged();
}

void InstallerController::setSelectedDisk(const QString& disk) {
    if (m_selectedDisk == disk)
        return;
    m_selectedDisk = disk;
    emit selectedDiskChanged();
    emit targetReadyChanged();
}

void InstallerController::setSelectedEspPartition(const QString& part) {
    if (m_selectedEspPartition == part)
        return;
    m_selectedEspPartition = part;
    emit selectedEspPartitionChanged();
    emit targetReadyChanged();
}

void InstallerController::setSelectedRootPartition(const QString& part) {
    if (m_selectedRootPartition == part)
        return;
    m_selectedRootPartition = part;
    emit selectedRootPartitionChanged();
    emit targetReadyChanged();
}

void InstallerController::setTouchEfiVars(bool touch) {
    if (m_touchEfiVars == touch)
        return;
    m_touchEfiVars = touch;
    emit touchEfiVarsChanged();
}

bool InstallerController::targetReady() const {
    if (m_installMode == QStringLiteral("partitions")) {
        return !m_selectedEspPartition.isEmpty()
            && !m_selectedRootPartition.isEmpty()
            && m_selectedEspPartition != m_selectedRootPartition;
    }
    return !m_selectedDisk.isEmpty();
}

void InstallerController::setNvidiaEnable(bool enable) {
    if (m_nvidiaEnable == enable)
        return;
    m_nvidiaEnable = enable;
    emit nvidiaEnableChanged();
}

void InstallerController::setNvidiaOpen(bool open) {
    if (m_nvidiaOpen == open)
        return;
    m_nvidiaOpen = open;
    emit nvidiaOpenChanged();
}

QString InstallerController::trBi(const QString& en, const QString& zh) const {
    return nadi::setup::trBi(m_chinese, en, zh);
}

void InstallerController::detectHardware() {
    QProcess proc;
    proc.start(QStringLiteral("lspci"), { QStringLiteral("-nn") });
    if (proc.waitForFinished(3000)) {
        const QString out = QString::fromUtf8(proc.readAllStandardOutput());
        QStringList gpus;
        for (const QString& line : out.split(QLatin1Char('\n'))) {
            if (line.contains(QStringLiteral("VGA compatible controller"))
                || line.contains(QStringLiteral("3D controller"))
                || line.contains(QStringLiteral("Display controller"))) {
                const qsizetype colon = line.indexOf(QStringLiteral(": "));
                gpus.append(colon > 0 ? line.mid(colon + 2).trimmed() : line.trimmed());
                if (line.contains(QStringLiteral("NVIDIA"), Qt::CaseInsensitive))
                    m_nvidiaDetected = true;
            }
        }
        m_gpuSummary = gpus.join(QStringLiteral("; "));
    }
    if (m_gpuSummary.isEmpty())
        m_gpuSummary = trBi(QStringLiteral("Standard DRM/KMS GPU"), QStringLiteral("标准 DRM/KMS 显卡"));
}

void InstallerController::refreshDisks() {
    QVariantList nextDisks;
    QVariantList nextEsp;
    QVariantList nextRoot;
    QProcess proc;
    proc.start(
        QStringLiteral("lsblk"),
        { QStringLiteral("-J"), QStringLiteral("-b"), QStringLiteral("-o"),
          QStringLiteral("NAME,PATH,SIZE,MODEL,TRAN,RM,TYPE,RO,LABEL,FSTYPE,PARTLABEL,PARTTYPE,UUID,MOUNTPOINTS") });

    if (proc.waitForFinished(4000) && proc.exitStatus() == QProcess::NormalExit && proc.exitCode() == 0) {
        const QJsonDocument doc = QJsonDocument::fromJson(proc.readAllStandardOutput());
        const QJsonArray devs = doc.object().value(QStringLiteral("blockdevices")).toArray();
        for (const QJsonValue& val : devs) {
            const QJsonObject obj = val.toObject();
            if (obj.value(QStringLiteral("type")).toString() != QStringLiteral("disk"))
                continue;
            const bool ro = obj.value(QStringLiteral("ro")).toBool(false);
            const QString name = obj.value(QStringLiteral("name")).toString();
            const qint64 sizeBytes = obj.value(QStringLiteral("size")).toVariant().toLongLong();
            if (ro || sizeBytes < (8LL * 1024 * 1024 * 1024) || name.startsWith(QStringLiteral("loop"))
                || name.startsWith(QStringLiteral("ram")) || name.startsWith(QStringLiteral("zram"))
                || name.startsWith(QStringLiteral("sr"))) {
                continue;
            }
            if (subtreeHasProtectedMount(obj))
                continue;

            const QString path = obj.value(QStringLiteral("path")).toString(QStringLiteral("/dev/") + name);
            QString model = obj.value(QStringLiteral("model")).toString().trimmed();
            if (model.isEmpty())
                model = QStringLiteral("Block Disk");
            const QString tran = obj.value(QStringLiteral("tran")).toString().toUpper();
            const bool rm = obj.value(QStringLiteral("rm")).toBool(false);

            QVariantMap item;
            item.insert(QStringLiteral("path"), path);
            item.insert(QStringLiteral("name"), name);
            item.insert(QStringLiteral("sizeBytes"), sizeBytes);
            item.insert(QStringLiteral("sizeDisplay"), formatBytes(sizeBytes));
            item.insert(QStringLiteral("model"), model);
            item.insert(QStringLiteral("transport"), tran.isEmpty() ? QStringLiteral("DISK") : tran);
            item.insert(QStringLiteral("removable"), rm);
            nextDisks.append(item);

            const QJsonArray children = obj.value(QStringLiteral("children")).toArray();
            for (const QJsonValue& cval : children) {
                const QJsonObject part = cval.toObject();
                if (part.value(QStringLiteral("type")).toString() != QStringLiteral("part"))
                    continue;
                if (part.value(QStringLiteral("ro")).toBool(false)
                    || hasAnyMountpoint(part)
                    || subtreeHasProtectedMount(part)) {
                    continue;
                }
                const qint64 pBytes = part.value(QStringLiteral("size")).toVariant().toLongLong();
                const QString pName = part.value(QStringLiteral("name")).toString();
                const QString pPath = part.value(QStringLiteral("path")).toString(QStringLiteral("/dev/") + pName);
                const QString fs = part.value(QStringLiteral("fstype")).toString().trimmed();
                const QString label = part.value(QStringLiteral("label")).toString().trimmed();
                const QString partLabel = part.value(QStringLiteral("partlabel")).toString().trimmed();
                const QString uuid = part.value(QStringLiteral("uuid")).toString().trimmed();

                QVariantMap pItem;
                pItem.insert(QStringLiteral("path"), pPath);
                pItem.insert(QStringLiteral("name"), pName);
                pItem.insert(QStringLiteral("diskPath"), path);
                pItem.insert(QStringLiteral("diskModel"), model);
                pItem.insert(QStringLiteral("sizeBytes"), pBytes);
                pItem.insert(QStringLiteral("sizeDisplay"), formatBytes(pBytes));
                pItem.insert(QStringLiteral("fstype"), fs);
                pItem.insert(QStringLiteral("label"), label);
                pItem.insert(QStringLiteral("partLabel"), partLabel);
                pItem.insert(QStringLiteral("uuid"), uuid);
                pItem.insert(QStringLiteral("isEmpty"), fs.isEmpty());

                if (pBytes >= (256LL * 1024 * 1024) && pBytes <= (4LL * 1024 * 1024 * 1024))
                    nextEsp.append(pItem);
                if (pBytes >= (12LL * 1024 * 1024 * 1024))
                    nextRoot.append(pItem);
            }
        }
    }

    m_disks = nextDisks;
    m_espPartitions = nextEsp;
    m_rootPartitions = nextRoot;
    emit disksChanged();

    const QString nextSelDisk = containsPathInList(m_disks, m_selectedDisk)
        ? m_selectedDisk
        : (m_disks.isEmpty() ? QString() : m_disks.first().toMap().value(QStringLiteral("path")).toString());
    setSelectedDisk(nextSelDisk);

    setSelectedEspPartition(
        pickSafeDefaultPart(m_espPartitions, m_selectedEspPartition, QStringLiteral("NADIEFI")));
    setSelectedRootPartition(
        pickSafeDefaultPart(m_rootPartitions, m_selectedRootPartition, QStringLiteral("NADI_ROOT")));
    emit targetReadyChanged();
}

QString InstallerController::translateStage(const QString& stage) const {
    if (stage == QStringLiteral("preparing"))
        return trBi(QStringLiteral("Preparing target disk..."), QStringLiteral("正在准备目标磁盘..."));
    if (stage == QStringLiteral("partitioning")) {
        return (m_installMode == QStringLiteral("partitions"))
            ? trBi(QStringLiteral("Validating and preparing target partitions..."), QStringLiteral("正在校验并清理目标分区..."))
            : trBi(QStringLiteral("Creating GPT partition table..."), QStringLiteral("正在创建 GPT 分区表..."));
    }
    if (stage == QStringLiteral("formatting"))
        return trBi(QStringLiteral("Formatting EFI & Btrfs partitions..."), QStringLiteral("正在格式化 EFI 与 Btrfs 分区..."));
    if (stage == QStringLiteral("subvolumes"))
        return trBi(QStringLiteral("Creating Btrfs subvolumes (@, @home, @nix, @log)..."), QStringLiteral("正在创建 Btrfs 子卷（@、@home、@nix、@log）..."));
    if (stage == QStringLiteral("generating_config"))
        return trBi(QStringLiteral("Generating hardware & filesystem configuration..."), QStringLiteral("正在生成硬件与文件系统配置..."));
    if (stage == QStringLiteral("copying_sources"))
        return trBi(QStringLiteral("Writing /etc/nadi declarative Flake..."), QStringLiteral("正在写入 /etc/nadi 声明式配置与离线源..."));
    if (stage == QStringLiteral("installing_system"))
        return trBi(QStringLiteral("Installing Nadi OS offline closure & systemd-boot..."), QStringLiteral("正在离线安装 Nadi OS 系统与 systemd-boot 引导..."));
    if (stage == QStringLiteral("copying_offline_closure"))
        return trBi(QStringLiteral("Copying offline system packages..."), QStringLiteral("正在写入离线系统组件..."));
    if (stage == QStringLiteral("finalizing"))
        return trBi(QStringLiteral("Preparing first-boot OOBE wizard..."), QStringLiteral("正在写入首次启动 OOBE 向导状态..."));
    if (stage == QStringLiteral("done"))
        return trBi(QStringLiteral("Installation completed"), QStringLiteral("安装已完成"));
    return stage;
}

void InstallerController::handleOutputChunk(const QByteArray& chunk) {
    m_lineBuf.append(chunk);
    int nl = -1;
    while ((nl = m_lineBuf.indexOf('\n')) >= 0) {
        const QString line = QString::fromUtf8(m_lineBuf.left(nl)).trimmed();
        m_lineBuf.remove(0, nl + 1);
        if (line.isEmpty())
            continue;

        if (line.startsWith(QStringLiteral("GRUB_CHAINLOAD_UUID:"))) {
            const QString uuid = line.mid(QStringLiteral("GRUB_CHAINLOAD_UUID:").size()).trimmed();
            if (!uuid.isEmpty() && m_installedEspUuid != uuid) {
                m_installedEspUuid = uuid;
                emit installedEspUuidChanged();
            }
            continue;
        }

        if (line.startsWith(QStringLiteral("PROGRESS:"))) {
            const QStringList parts = line.split(QLatin1Char(':'));
            if (parts.size() >= 3) {
                bool ok = false;
                const int pct = parts.at(1).toInt(&ok);
                if (ok) {
                    m_progress = qBound(0, pct, 100);
                    emit progressChanged();
                }
                m_statusStage = parts.at(2);
                m_statusText = translateStage(m_statusStage);
                emit statusTextChanged();
                continue;
            }
        }

        if (m_logs.size() > 64000)
            m_logs = m_logs.right(48000);
        if (!m_logs.isEmpty())
            m_logs.append(QLatin1Char('\n'));
        m_logs.append(line);
        emit logsChanged();
    }
}

void InstallerController::startInstall() {
    if (m_installing || !targetReady() || !m_uefiSupported)
        return;

    m_installing = true;
    m_installFinished = false;
    m_installSuccess = false;
    m_installedEspUuid.clear();
    m_progress = 1;
    m_statusStage = QStringLiteral("preparing");
    m_statusText = translateStage(m_statusStage);
    m_errorMessage.clear();
    m_logs.clear();
    m_lineBuf.clear();

    emit installingChanged();
    emit installFinishedChanged();
    emit installSuccessChanged();
    emit installedEspUuidChanged();
    emit progressChanged();
    emit statusTextChanged();
    emit errorMessageChanged();
    emit logsChanged();

    if (m_proc) {
        m_proc->deleteLater();
        m_proc = nullptr;
    }

    m_proc = new QProcess(this);
    m_proc->setProcessChannelMode(QProcess::MergedChannels);
    connect(m_proc, &QProcess::readyReadStandardOutput, this, [this]() {
        if (m_proc)
            handleOutputChunk(m_proc->readAllStandardOutput());
    });
    connect(m_proc, &QProcess::finished, this, [this](int exitCode, QProcess::ExitStatus exitStatus) {
        if (m_proc && !m_lineBuf.isEmpty())
            handleOutputChunk("\n");
        m_installing = false;
        m_installFinished = true;
        m_installSuccess = (exitStatus == QProcess::NormalExit && exitCode == 0);
        if (m_installSuccess) {
            m_progress = 100;
            m_statusStage = QStringLiteral("done");
            m_statusText = translateStage(m_statusStage);
            emit progressChanged();
            emit statusTextChanged();
        } else {
            m_errorMessage = trBi(
                QStringLiteral("Installation failed (exit code %1). Check log details below.").arg(exitCode),
                QStringLiteral("安装失败（退出码 %1），请展开下方日志查看详情。").arg(exitCode));
            emit errorMessageChanged();
        }
        emit installingChanged();
        emit installFinishedChanged();
        emit installSuccessChanged();
    });

    const QString locale = m_chinese ? QStringLiteral("zh_CN.UTF-8") : QStringLiteral("en_US.UTF-8");
    QStringList args = {
        QStringLiteral("/run/current-system/sw/bin/nadi-install-backend"),
        QStringLiteral("--mode"),
        m_installMode,
    };
    if (m_installMode == QStringLiteral("partitions")) {
        args << QStringLiteral("--esp-part") << m_selectedEspPartition
             << QStringLiteral("--root-part") << m_selectedRootPartition;
    } else {
        args << QStringLiteral("--disk") << m_selectedDisk;
    }
    args << QStringLiteral("--touch-efivars") << (m_touchEfiVars ? QStringLiteral("1") : QStringLiteral("0"))
         << QStringLiteral("--nvidia") << (m_nvidiaEnable ? QStringLiteral("1") : QStringLiteral("0"))
         << QStringLiteral("--nvidia-open") << (m_nvidiaOpen ? QStringLiteral("1") : QStringLiteral("0"))
         << QStringLiteral("--locale") << locale;
    const QString pkexecBin = QFileInfo::exists(QStringLiteral("/run/wrappers/bin/pkexec"))
        ? QStringLiteral("/run/wrappers/bin/pkexec")
        : QStringLiteral("pkexec");
    m_proc->start(pkexecBin, args);
}

void InstallerController::rebootNow() {
    QProcess::startDetached(QStringLiteral("systemctl"), { QStringLiteral("reboot") });
}

} // namespace nadi::setup
