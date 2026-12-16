#include "oobe_controller.hpp"
#include "setup_common.hpp"

#include <QCoreApplication>
#include <QDebug>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcessEnvironment>
#include <QRegularExpression>
#include <QScreen>
#include <QStandardPaths>
#include <QUuid>

#include <cerrno>
#include <cmath>
#include <cstring>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

namespace nadi::setup {

namespace {

bool writeExact(int fd, const void* buf, size_t len) {
    const char* ptr = static_cast<const char*>(buf);
    size_t sent = 0;
    while (sent < len) {
        const ssize_t n = ::write(fd, ptr + sent, len - sent);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            return false;
        }
        sent += static_cast<size_t>(n);
    }
    return true;
}

bool readExact(int fd, void* buf, size_t len) {
    char* ptr = static_cast<char*>(buf);
    size_t got = 0;
    while (got < len) {
        const ssize_t n = ::read(fd, ptr + got, len - got);
        if (n == 0)
            return false;
        if (n < 0) {
            if (errno == EINTR)
                continue;
            return false;
        }
        got += static_cast<size_t>(n);
    }
    return true;
}

int connectUnixSocket(const QString& path, int timeoutMs, QString& errOut) {
    const QByteArray utf8 = path.toUtf8();
    sockaddr_un addr{};
    if (utf8.isEmpty() || static_cast<size_t>(utf8.size()) >= sizeof(addr.sun_path)) {
        errOut = QStringLiteral("Invalid Unix socket path: %1").arg(path);
        return -1;
    }

    const int fd = ::socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) {
        errOut = QStringLiteral("socket() failed: %1").arg(QString::fromLocal8Bit(std::strerror(errno)));
        return -1;
    }

    timeval tv{};
    tv.tv_sec = timeoutMs / 1000;
    tv.tv_usec = (timeoutMs % 1000) * 1000;
    ::setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    ::setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

    addr.sun_family = AF_UNIX;
    std::memcpy(addr.sun_path, utf8.constData(), static_cast<size_t>(utf8.size()) + 1);

    if (::connect(fd, reinterpret_cast<const sockaddr*>(&addr), sizeof(addr)) != 0) {
        errOut = QStringLiteral("connect(%1) failed: %2")
                     .arg(path, QString::fromLocal8Bit(std::strerror(errno)));
        ::close(fd);
        return -1;
    }
    return fd;
}

} // namespace

OobeController::OobeController(QObject* parent)
    : QObject(parent)
    , m_osName(readOsName())
    , m_wallpaperPath(resolveBackdropWallpaper())
    , m_greetdSocket(qEnvironmentVariable("GREETD_SOCK"))
    , m_ipcSocket(qEnvironmentVariable("VEYRA_IPC_SOCKET"))
    , m_handoffSocket(qEnvironmentVariable("VEYRA_HANDOFF_SOCKET"))
    , m_sessionCmd({ QStringLiteral("veyra-session") })
    , m_chinese(detectSystemChineseLocale()) {
    loadPendingLanguage();
    detectRecommendedScale();
    initTimezones();
    refreshNetworkStatus();
}

void OobeController::detectRecommendedScale() {
    static constexpr double kSteps[] = { 1.0, 1.25, 1.5, 1.75, 2.0 };
    auto snapStep = [](double raw) {
        double best = kSteps[0];
        double bestDist = std::abs(raw - best);
        for (double cand : kSteps) {
            const double dist = std::abs(raw - cand);
            if (dist < bestDist) {
                best = cand;
                bestDist = dist;
            }
        }
        return best;
    };

    if (!m_ipcSocket.isEmpty()) {
        QJsonObject reply;
        QJsonObject stateObj;
        QString err;
        if (compositorIpcRoundTrip(QByteArrayLiteral("{\"version\":1,\"cmd\":\"get_state\"}\n"), reply, err, &stateObj)
            && !stateObj.isEmpty()) {
            const QJsonObject outObj = stateObj.value(QStringLiteral("output")).toObject();
            const double rec = outObj.value(QStringLiteral("recommended_scale")).toDouble(0.0);
            if (rec >= 0.99 && rec <= 2.5) {
                m_recommendedScale = snapStep(rec);
                return;
            }
        }
    }

    if (auto* app = qobject_cast<QGuiApplication*>(QCoreApplication::instance())) {
        if (QScreen* screen = app->primaryScreen()) {
            const qreal dpr = screen->devicePixelRatio();
            const QSize pxSize = screen->size() * dpr;
            const QSizeF mmSize = screen->physicalSize();
            const double w = static_cast<double>(pxSize.width());
            const double h = static_cast<double>(pxSize.height());
            const double mmW = static_cast<double>(mmSize.width());
            const double mmH = static_cast<double>(mmSize.height());
            if (mmW >= 120.0 && mmH >= 70.0 && mmW <= 2500.0 && mmH <= 1500.0 && w > 0.0 && h > 0.0) {
                const double diagPx = std::hypot(w, h);
                const double diagIn = std::hypot(mmW, mmH) / 25.4;
                if (diagIn > 1.0) {
                    const double dpi = diagPx / diagIn;
                    const double clamped = std::clamp(dpi / 110.0, 1.0, 2.0);
                    m_recommendedScale = snapStep(clamped);
                    return;
                }
            }
            if (pxSize.width() >= 5120 || pxSize.height() >= 2880)
                m_recommendedScale = 2.0;
            else if (pxSize.width() >= 3840 || pxSize.height() >= 2160)
                m_recommendedScale = 1.5;
            else
                m_recommendedScale = 1.0;
        }
    }
}

void OobeController::previewScale(double scale) {
    if (m_ipcSocket.isEmpty() || !std::isfinite(scale) || scale <= 0.0)
        return;
    const QByteArray cmd = QJsonDocument(QJsonObject{
        { QStringLiteral("version"), 1 },
        { QStringLiteral("cmd"), QStringLiteral("set_output_policy") },
        { QStringLiteral("scale"), scale },
        { QStringLiteral("prism_mode"), QStringLiteral("auto") },
        { QStringLiteral("render_scale"), QJsonValue::Null },
    }).toJson(QJsonDocument::Compact) + '\n';
    QJsonObject ignored;
    QString err;
    (void)compositorIpcRoundTrip(cmd, ignored, err);
}

void OobeController::loadPendingLanguage() {
    QFile f(QStringLiteral("/var/lib/nadi/oobe-pending"));
    if (f.open(QIODevice::ReadOnly)) {
        const QJsonDocument doc = QJsonDocument::fromJson(f.readAll());
        const QString lang = doc.object().value(QStringLiteral("language")).toString();
        if (!lang.isEmpty())
            m_chinese = lang.startsWith(QStringLiteral("zh"), Qt::CaseInsensitive);
    }
}

void OobeController::initTimezones() {
    struct TzItem {
        const char* id;
        const char* labelEn;
        const char* labelZh;
    };
    static constexpr TzItem kTimezones[] = {
        { "Asia/Shanghai", "Beijing / Shanghai (UTC+8)", "北京 / 上海 (UTC+8)" },
        { "Asia/Hong_Kong", "Hong Kong (UTC+8)", "中国香港 (UTC+8)" },
        { "Asia/Taipei", "Taipei (UTC+8)", "中国台北 (UTC+8)" },
        { "Asia/Singapore", "Singapore (UTC+8)", "新加坡 (UTC+8)" },
        { "Asia/Tokyo", "Tokyo (UTC+9)", "东京 (UTC+9)" },
        { "Asia/Seoul", "Seoul (UTC+9)", "首尔 (UTC+9)" },
        { "UTC", "Coordinated Universal Time (UTC)", "协调世界时 (UTC)" },
        { "Europe/London", "London (GMT/BST)", "伦敦 (GMT/BST)" },
        { "Europe/Berlin", "Berlin / Central Europe", "柏林 / 中欧" },
        { "America/Los_Angeles", "Los Angeles (Pacific)", "洛杉矶 (太平洋时间)" },
        { "America/New_York", "New York (Eastern)", "纽约 (美国东部)" },
    };
    QVariantList list;
    for (const auto& tz : kTimezones) {
        QVariantMap item;
        item.insert(QStringLiteral("id"), QString::fromLatin1(tz.id));
        item.insert(QStringLiteral("labelEn"), QString::fromUtf8(tz.labelEn));
        item.insert(QStringLiteral("labelZh"), QString::fromUtf8(tz.labelZh));
        list.append(item);
    }
    m_timezones = list;
}

void OobeController::setGreetdSocketPath(const QString& path) { m_greetdSocket = path; }
void OobeController::setCompositorIpcSocketPath(const QString& path) { m_ipcSocket = path; }
void OobeController::setHandoffSocketPath(const QString& path) { m_handoffSocket = path; }
void OobeController::setSessionCommand(const QStringList& cmd) {
    if (!cmd.isEmpty())
        m_sessionCmd = cmd;
}
void OobeController::setWallpaperPath(const QString& path) { m_wallpaperPath = resolveBackdropWallpaper(path); }

void OobeController::setChinese(bool chinese) {
    if (m_chinese == chinese)
        return;
    m_chinese = chinese;
    emit chineseChanged();
    if (!m_statusStage.isEmpty()) {
        m_statusText = translateStage(m_statusStage);
        emit statusTextChanged();
    }
}

QString OobeController::trBi(const QString& en, const QString& zh) const {
    return nadi::setup::trBi(m_chinese, en, zh);
}

void OobeController::refreshNetworkStatus() {
    QProcess proc;
    proc.start(QStringLiteral("nmcli"), { QStringLiteral("-t"), QStringLiteral("-f"), QStringLiteral("TYPE,STATE,CONNECTION"), QStringLiteral("device") });
    if (proc.waitForFinished(2500) && proc.exitCode() == 0) {
        const QString out = QString::fromUtf8(proc.readAllStandardOutput());
        for (const QString& line : out.split(QLatin1Char('\n'))) {
            const QStringList parts = line.split(QLatin1Char(':'));
            if (parts.size() >= 3 && parts.at(1) == QStringLiteral("connected")) {
                m_activeNetwork = parts.at(2).isEmpty() ? parts.at(0) : parts.at(2);
                emit activeNetworkChanged();
                return;
            }
        }
    }
    m_activeNetwork.clear();
    emit activeNetworkChanged();
}

void OobeController::scanWifi() {
    if (m_networkBusy)
        return;
    m_networkBusy = true;
    emit networkBusyChanged();

    auto* proc = new QProcess(this);
    connect(proc, &QProcess::finished, this, [this, proc](int exitCode, QProcess::ExitStatus status) {
        proc->deleteLater();
        QVariantList nets;
        QStringList seen;
        if (status == QProcess::NormalExit && exitCode == 0) {
            const QString out = QString::fromUtf8(proc->readAllStandardOutput());
            for (const QString& line : out.split(QLatin1Char('\n'))) {
                if (line.trimmed().isEmpty())
                    continue;
                // Format: IN-USE:SSID:SIGNAL:SECURITY
                const QStringList parts = line.split(QLatin1Char(':'));
                if (parts.size() < 4)
                    continue;
                const QString ssid = parts.at(1).trimmed();
                if (ssid.isEmpty() || seen.contains(ssid))
                    continue;
                seen.append(ssid);
                QVariantMap net;
                net.insert(QStringLiteral("inUse"), parts.at(0) == QStringLiteral("*"));
                net.insert(QStringLiteral("ssid"), ssid);
                net.insert(QStringLiteral("signal"), parts.at(2).toInt());
                net.insert(QStringLiteral("security"), parts.at(3));
                nets.append(net);
            }
        }
        m_wifiNetworks = nets;
        emit wifiNetworksChanged();
        refreshNetworkStatus();
        m_networkBusy = false;
        emit networkBusyChanged();
    });

    proc->start(
        QStringLiteral("nmcli"),
        { QStringLiteral("-t"), QStringLiteral("-f"), QStringLiteral("IN-USE,SSID,SIGNAL,SECURITY"),
          QStringLiteral("device"), QStringLiteral("wifi"), QStringLiteral("list"), QStringLiteral("--rescan"), QStringLiteral("yes") });
}

void OobeController::connectWifi(const QString& ssid, const QString& password) {
    if (m_networkBusy || ssid.trimmed().isEmpty())
        return;
    m_networkBusy = true;
    m_networkMessage.clear();
    emit networkBusyChanged();
    emit networkMessageChanged();

    auto* proc = new QProcess(this);
    proc->setProcessChannelMode(QProcess::MergedChannels);
    connect(proc, &QProcess::finished, this, [this, proc, ssid](int exitCode, QProcess::ExitStatus status) {
        proc->deleteLater();
        m_networkBusy = false;
        emit networkBusyChanged();
        refreshNetworkStatus();
        if (status == QProcess::NormalExit && exitCode == 0) {
            m_networkMessage = trBi(
                QStringLiteral("Connected to %1").arg(ssid),
                QStringLiteral("已连接到 %1").arg(ssid));
        } else {
            m_networkMessage = trBi(
                QStringLiteral("Failed to connect to %1").arg(ssid),
                QStringLiteral("连接 %1 失败").arg(ssid));
        }
        emit networkMessageChanged();
        scanWifi();
    });

    QStringList args = { QStringLiteral("device"), QStringLiteral("wifi"), QStringLiteral("connect"), ssid };
    if (!password.isEmpty()) {
        args << QStringLiteral("password") << password;
    }
    proc->start(QStringLiteral("nmcli"), args);
}

QString OobeController::validateAccount(
    const QString& username,
    const QString& password,
    const QString& confirmPassword,
    const QString& hostname) const {
    const QString u = username.trimmed();
    static const QRegularExpression userRe(QStringLiteral("^[a-z_][a-z0-9_-]{0,31}$"));
    static const QStringList reserved = { QStringLiteral("root"), QStringLiteral("greeter"), QStringLiteral("live"), QStringLiteral("nobody") };
    if (!userRe.match(u).hasMatch() || reserved.contains(u)) {
        return trBi(
            QStringLiteral("Username must start with a lowercase letter and contain only [a-z0-9_-]."),
            QStringLiteral("用户名需以小写字母开头，且仅包含小写字母、数字、下划线或连字符（不能为 root/greeter/live）。"));
    }
    if (password.isEmpty()) {
        return trBi(QStringLiteral("Password cannot be empty."), QStringLiteral("密码不能为空。"));
    }
    if (password != confirmPassword) {
        return trBi(QStringLiteral("Passwords do not match."), QStringLiteral("两次输入的密码不一致。"));
    }
    static const QRegularExpression hostRe(QStringLiteral("^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$"));
    if (!hostRe.match(hostname.trimmed()).hasMatch()) {
        return trBi(QStringLiteral("Invalid device hostname."), QStringLiteral("设备名称格式无效（仅限字母、数字和连字符）。"));
    }
    return {};
}

QString OobeController::translateStage(const QString& stage) const {
    if (stage == QStringLiteral("timezone"))
        return trBi(QStringLiteral("Applying timezone and hostname..."), QStringLiteral("正在配置时区与设备名称..."));
    if (stage == QStringLiteral("user"))
        return trBi(QStringLiteral("Creating your administrator account..."), QStringLiteral("正在创建您的个人账户..."));
    if (stage == QStringLiteral("desktop_config"))
        return trBi(QStringLiteral("Writing Veyra desktop & Monet preferences..."), QStringLiteral("正在写入 Veyra 桌面与莫奈偏好..."));
    if (stage == QStringLiteral("system_state"))
        return trBi(QStringLiteral("Updating declarative /etc/nadi/state.json..."), QStringLiteral("正在更新声明式系统状态..."));
    if (stage == QStringLiteral("nixos_rebuild"))
        return trBi(QStringLiteral("Activating NixOS configuration..."), QStringLiteral("正在应用并切换系统代际..."));
    if (stage == QStringLiteral("cleanup"))
        return trBi(QStringLiteral("Finalizing first-boot setup..."), QStringLiteral("正在完成初始化清理..."));
    if (stage == QStringLiteral("done"))
        return trBi(QStringLiteral("Entering desktop..."), QStringLiteral("正在进入桌面..."));
    return stage;
}

void OobeController::handleOutputChunk(const QByteArray& chunk) {
    m_lineBuf.append(chunk);
    int nl = -1;
    while ((nl = m_lineBuf.indexOf('\n')) >= 0) {
        const QString line = QString::fromUtf8(m_lineBuf.left(nl)).trimmed();
        m_lineBuf.remove(0, nl + 1);
        if (line.isEmpty())
            continue;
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
            }
        } else {
            qWarning() << "[nadi-oobe-apply]" << line;
            m_lastHelperOutput = line;
        }
    }
}

void OobeController::applySetup(
    const QString& fullName,
    const QString& username,
    const QString& password,
    const QString& hostname,
    const QString& timezone,
    const QString& colorScheme,
    const QString& accentColor,
    bool dynamicWallpaper,
    double scale,
    const QString& greeterMode,
    bool flatpakEnable,
    bool xwaylandEnable) {
    if (m_applying || m_handoffPending)
        return;

    const QString err = validateAccount(username, password, password, hostname);
    if (!err.isEmpty()) {
        m_errorMessage = err;
        emit errorMessageChanged();
        return;
    }

    m_applying = true;
    m_progress = 5;
    m_statusStage = QStringLiteral("timezone");
    m_statusText = translateStage(m_statusStage);
    m_errorMessage.clear();
    m_lastHelperOutput.clear();
    m_lineBuf.clear();
    m_pendingUser = username.trimmed();
    m_pendingPass = password;

    emit applyingChanged();
    emit progressChanged();
    emit statusTextChanged();
    emit errorMessageChanged();

    const QString tmpPayload = QStringLiteral("/tmp/nadi-oobe-%1.json")
                                   .arg(QUuid::createUuid().toString(QUuid::WithoutBraces));
    QFile f(tmpPayload);
    if (!f.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        m_applying = false;
        m_errorMessage = trBi(QStringLiteral("Failed to write setup payload."), QStringLiteral("无法写入初始化参数文件。"));
        emit applyingChanged();
        emit errorMessageChanged();
        return;
    }
    f.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);

    const QJsonObject payload{
        { QStringLiteral("fullName"), fullName.trimmed() },
        { QStringLiteral("username"), m_pendingUser },
        { QStringLiteral("password"), m_pendingPass },
        { QStringLiteral("hostname"), hostname.trimmed() },
        { QStringLiteral("timezone"), timezone.trimmed() },
        { QStringLiteral("language"), m_chinese ? QStringLiteral("zh_CN") : QStringLiteral("en_US") },
        { QStringLiteral("colorScheme"), colorScheme == QStringLiteral("light") ? QStringLiteral("light") : QStringLiteral("dark") },
        { QStringLiteral("accentColor"), accentColor },
        { QStringLiteral("dynamicWallpaper"), dynamicWallpaper },
        { QStringLiteral("scale"), scale },
        { QStringLiteral("greeterMode"), greeterMode == QStringLiteral("greetd-handoff") ? QStringLiteral("greetd-handoff") : QStringLiteral("session-lock") },
        { QStringLiteral("flatpakEnable"), flatpakEnable },
        { QStringLiteral("xwaylandEnable"), xwaylandEnable },
    };
    f.write(QJsonDocument(payload).toJson(QJsonDocument::Compact));
    f.close();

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
        if (exitStatus != QProcess::NormalExit || exitCode != 0) {
            m_applying = false;
            m_errorMessage = trBi(
                QStringLiteral("System setup helper failed (exit %1).").arg(exitCode),
                QStringLiteral("系统初始化应用失败（退出码 %1）。").arg(exitCode));
            if (!m_lastHelperOutput.isEmpty())
                m_errorMessage += QStringLiteral(" ") + m_lastHelperOutput;
            emit applyingChanged();
            emit errorMessageChanged();
            return;
        }

        QString authErr;
        if (!authenticateUserWithGreetd(m_pendingUser, m_pendingPass, authErr)) {
            m_applying = false;
            m_errorMessage = authErr;
            emit applyingChanged();
            emit errorMessageChanged();
            return;
        }

        m_applying = false;
        m_handoffPending = true;
        m_progress = 100;
        m_statusStage = QStringLiteral("done");
        m_statusText = translateStage(m_statusStage);
        emit applyingChanged();
        emit handoffPendingChanged();
        emit progressChanged();
        emit statusTextChanged();
        emit applySucceeded();
    });

    const QString pkexecBin = QFileInfo::exists(QStringLiteral("/run/wrappers/bin/pkexec"))
        ? QStringLiteral("/run/wrappers/bin/pkexec")
        : QStringLiteral("pkexec");
    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.insert(QStringLiteral("SHELL"), QStringLiteral("/bin/sh"));
    m_proc->setProcessEnvironment(env);
    m_proc->start(
        pkexecBin,
        { QStringLiteral("/run/current-system/sw/bin/nadi-oobe-apply"), tmpPayload });
}

bool OobeController::greetdRoundTrip(const QByteArray& payload, QByteArray& responseOut, QString& errOut) const {
    const int fd = connectUnixSocket(m_greetdSocket, 5000, errOut);
    if (fd < 0)
        return false;

    const quint32 outLen = static_cast<quint32>(payload.size());
    if (!writeExact(fd, &outLen, sizeof(outLen)) || !writeExact(fd, payload.constData(), outLen)) {
        errOut = QStringLiteral("Failed writing to GREETD_SOCK");
        ::close(fd);
        return false;
    }

    quint32 inLen = 0;
    if (!readExact(fd, &inLen, sizeof(inLen)) || inLen == 0 || inLen > (1024U * 1024U)) {
        errOut = QStringLiteral("Invalid response header from GREETD_SOCK");
        ::close(fd);
        return false;
    }

    responseOut.resize(static_cast<int>(inLen));
    if (!readExact(fd, responseOut.data(), inLen)) {
        errOut = QStringLiteral("Truncated response payload from GREETD_SOCK");
        ::close(fd);
        return false;
    }
    ::close(fd);
    return true;
}

void OobeController::sendCancelSessionBestEffort() const {
    if (m_greetdSocket.isEmpty())
        return;
    const QByteArray payload = QJsonDocument(QJsonObject{
        { QStringLiteral("type"), QStringLiteral("cancel_session") },
    }).toJson(QJsonDocument::Compact);
    QByteArray ignored;
    QString err;
    (void)greetdRoundTrip(payload, ignored, err);
}

bool OobeController::authenticateUserWithGreetd(const QString& username, const QString& password, QString& errOut) {
    QByteArray req = QJsonDocument(QJsonObject{
        { QStringLiteral("type"), QStringLiteral("create_session") },
        { QStringLiteral("username"), username },
    }).toJson(QJsonDocument::Compact);

    QByteArray respBytes;
    if (!greetdRoundTrip(req, respBytes, errOut))
        return false;

    for (int step = 0; step < 8; ++step) {
        const QJsonObject obj = QJsonDocument::fromJson(respBytes).object();
        const QString type = obj.value(QStringLiteral("type")).toString();
        if (type == QStringLiteral("success"))
            return true;
        if (type == QStringLiteral("error")) {
            sendCancelSessionBestEffort();
            errOut = obj.value(QStringLiteral("description")).toString();
            if (errOut.isEmpty())
                errOut = trBi(QStringLiteral("Failed starting user session."), QStringLiteral("创建新用户会话失败。"));
            return false;
        }
        if (type == QStringLiteral("auth_message")) {
            const QString msgType = obj.value(QStringLiteral("auth_message_type")).toString();
            QJsonObject reply{ { QStringLiteral("type"), QStringLiteral("post_auth_message_response") } };
            reply.insert(
                QStringLiteral("response"),
                (msgType == QStringLiteral("secret") || msgType == QStringLiteral("visible"))
                    ? QJsonValue(password)
                    : QJsonValue::Null);
            req = QJsonDocument(reply).toJson(QJsonDocument::Compact);
            if (!greetdRoundTrip(req, respBytes, errOut))
                return false;
            continue;
        }
        break;
    }
    sendCancelSessionBestEffort();
    errOut = trBi(QStringLiteral("Unexpected greetd state."), QStringLiteral("greetd 返回未知状态。"));
    return false;
}

bool OobeController::compositorIpcRoundTrip(
    const QByteArray& cmd,
    QJsonObject& replyOut,
    QString& errOut,
    QJsonObject* stateOut) const {
    if (m_ipcSocket.isEmpty())
        return false;
    const int fd = connectUnixSocket(m_ipcSocket, 2000, errOut);
    if (fd < 0)
        return false;

    if (!writeExact(fd, cmd.constData(), static_cast<size_t>(cmd.size()))) {
        errOut = QStringLiteral("Failed writing to VEYRA_IPC_SOCKET");
        ::close(fd);
        return false;
    }

    QByteArray buffer;
    char chunk[4096];
    for (int iter = 0; iter < 64; ++iter) {
        const ssize_t n = ::read(fd, chunk, sizeof(chunk));
        if (n <= 0)
            break;
        buffer.append(chunk, static_cast<int>(n));
        int nl = -1;
        while ((nl = buffer.indexOf('\n')) >= 0) {
            const QByteArray line = buffer.left(nl).trimmed();
            buffer.remove(0, nl + 1);
            const QJsonObject obj = QJsonDocument::fromJson(line).object();
            const QString msgType = obj.value(QStringLiteral("type")).toString();
            if (msgType == QStringLiteral("state") && stateOut != nullptr) {
                *stateOut = obj;
            } else if (msgType == QStringLiteral("reply")) {
                replyOut = obj;
                const bool ok = obj.value(QStringLiteral("ok")).toBool(false);
                ::close(fd);
                return ok;
            }
        }
    }
    ::close(fd);
    return false;
}

bool OobeController::notifyCompositorPrepareHandoff(QString& errOut) const {
    if (m_ipcSocket.isEmpty())
        return true;
    QJsonObject reply;
    return compositorIpcRoundTrip(QByteArrayLiteral("{\"version\":1,\"cmd\":\"prepare_handoff\"}\n"), reply, errOut);
}

void OobeController::completeHandoff() {
    QJsonArray cmdArr;
    for (const QString& part : m_sessionCmd)
        cmdArr.append(part);

    QJsonArray envArr;
    envArr.append(QStringLiteral("VEYRA_HANDOFF_ENTRANCE=1"));
    if (!m_handoffSocket.isEmpty())
        envArr.append(QStringLiteral("VEYRA_HANDOFF_SOCKET=%1").arg(m_handoffSocket));

    const QByteArray req = QJsonDocument(QJsonObject{
        { QStringLiteral("type"), QStringLiteral("start_session") },
        { QStringLiteral("cmd"), cmdArr },
        { QStringLiteral("env"), envArr },
    }).toJson(QJsonDocument::Compact);

    QByteArray respBytes;
    QString err;
    if (!greetdRoundTrip(req, respBytes, err)
        || QJsonDocument::fromJson(respBytes).object().value(QStringLiteral("type")).toString() != QStringLiteral("success")) {
        m_handoffPending = false;
        emit handoffPendingChanged();
        sendCancelSessionBestEffort();
        m_errorMessage = err.isEmpty()
            ? trBi(QStringLiteral("Failed starting user desktop session."), QStringLiteral("启动用户桌面会话失败。"))
            : err;
        emit errorMessageChanged();
        return;
    }

    QString ipcErr;
    (void)notifyCompositorPrepareHandoff(ipcErr);
    emit handoffStarted();
    QCoreApplication::quit();
}

} // namespace nadi::setup
