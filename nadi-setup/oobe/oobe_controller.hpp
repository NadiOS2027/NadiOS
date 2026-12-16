#pragma once

#include <QObject>
#include <QProcess>
#include <QStringList>
#include <QVariantList>

namespace nadi::setup {

class OobeController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString osName READ osName CONSTANT)
    Q_PROPERTY(QString wallpaperPath READ wallpaperPath CONSTANT)
    Q_PROPERTY(bool chinese READ chinese WRITE setChinese NOTIFY chineseChanged)
    Q_PROPERTY(QVariantList wifiNetworks READ wifiNetworks NOTIFY wifiNetworksChanged)
    Q_PROPERTY(QString activeNetwork READ activeNetwork NOTIFY activeNetworkChanged)
    Q_PROPERTY(bool networkBusy READ networkBusy NOTIFY networkBusyChanged)
    Q_PROPERTY(QString networkMessage READ networkMessage NOTIFY networkMessageChanged)
    Q_PROPERTY(QVariantList timezones READ timezones CONSTANT)
    Q_PROPERTY(double recommendedScale READ recommendedScale CONSTANT)
    Q_PROPERTY(bool applying READ applying NOTIFY applyingChanged)
    Q_PROPERTY(bool handoffPending READ handoffPending NOTIFY handoffPendingChanged)
    Q_PROPERTY(int progress READ progress NOTIFY progressChanged)
    Q_PROPERTY(QString statusText READ statusText NOTIFY statusTextChanged)
    Q_PROPERTY(QString errorMessage READ errorMessage NOTIFY errorMessageChanged)

public:
    explicit OobeController(QObject* parent = nullptr);

    void setGreetdSocketPath(const QString& path);
    void setCompositorIpcSocketPath(const QString& path);
    void setHandoffSocketPath(const QString& path);
    void setSessionCommand(const QStringList& cmd);
    void setWallpaperPath(const QString& path);

    [[nodiscard]] QString osName() const { return m_osName; }
    [[nodiscard]] QString wallpaperPath() const { return m_wallpaperPath; }
    [[nodiscard]] bool chinese() const { return m_chinese; }
    void setChinese(bool chinese);

    [[nodiscard]] QVariantList wifiNetworks() const { return m_wifiNetworks; }
    [[nodiscard]] QString activeNetwork() const { return m_activeNetwork; }
    [[nodiscard]] bool networkBusy() const { return m_networkBusy; }
    [[nodiscard]] QString networkMessage() const { return m_networkMessage; }
    [[nodiscard]] QVariantList timezones() const { return m_timezones; }
    [[nodiscard]] double recommendedScale() const { return m_recommendedScale; }

    [[nodiscard]] bool applying() const { return m_applying; }
    [[nodiscard]] bool handoffPending() const { return m_handoffPending; }
    [[nodiscard]] int progress() const { return m_progress; }
    [[nodiscard]] QString statusText() const { return m_statusText; }
    [[nodiscard]] QString errorMessage() const { return m_errorMessage; }

    Q_INVOKABLE QString trBi(const QString& en, const QString& zh) const;
    Q_INVOKABLE void previewScale(double scale);
    Q_INVOKABLE void scanWifi();
    Q_INVOKABLE void connectWifi(const QString& ssid, const QString& password);
    Q_INVOKABLE QString validateAccount(
        const QString& username,
        const QString& password,
        const QString& confirmPassword,
        const QString& hostname) const;

    Q_INVOKABLE void applySetup(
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
        bool xwaylandEnable);

    Q_INVOKABLE void completeHandoff();

signals:
    void chineseChanged();
    void wifiNetworksChanged();
    void activeNetworkChanged();
    void networkBusyChanged();
    void networkMessageChanged();
    void applyingChanged();
    void handoffPendingChanged();
    void progressChanged();
    void statusTextChanged();
    void errorMessageChanged();
    void applySucceeded();
    void handoffStarted();

private:
    void loadPendingLanguage();
    void detectRecommendedScale();
    void initTimezones();
    void refreshNetworkStatus();
    void handleOutputChunk(const QByteArray& chunk);
    QString translateStage(const QString& stage) const;

    bool authenticateUserWithGreetd(const QString& username, const QString& password, QString& errOut);
    bool greetdRoundTrip(const QByteArray& payload, QByteArray& responseOut, QString& errOut) const;
    void sendCancelSessionBestEffort() const;
    bool compositorIpcRoundTrip(
        const QByteArray& cmd,
        QJsonObject& replyOut,
        QString& errOut,
        QJsonObject* stateOut = nullptr) const;
    bool notifyCompositorPrepareHandoff(QString& errOut) const;

    QString m_osName;
    QString m_wallpaperPath;
    QString m_greetdSocket;
    QString m_ipcSocket;
    QString m_handoffSocket;
    QStringList m_sessionCmd;

    bool m_chinese = true;
    double m_recommendedScale = 1.0;
    QVariantList m_wifiNetworks;
    QString m_activeNetwork;
    bool m_networkBusy = false;
    QString m_networkMessage;
    QVariantList m_timezones;

    bool m_applying = false;
    bool m_handoffPending = false;
    int m_progress = 0;
    QString m_statusStage;
    QString m_statusText;
    QString m_errorMessage;
    QString m_lastHelperOutput;
    QString m_pendingUser;
    QString m_pendingPass;
    QByteArray m_lineBuf;
    QProcess* m_proc = nullptr;
};

} // namespace nadi::setup
