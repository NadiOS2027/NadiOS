#pragma once

#include <QObject>
#include <QProcess>
#include <QVariantList>

namespace nadi::setup {

class InstallerController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString osName READ osName CONSTANT)
    Q_PROPERTY(QString wallpaperPath READ wallpaperPath CONSTANT)
    Q_PROPERTY(bool chinese READ chinese WRITE setChinese NOTIFY chineseChanged)
    Q_PROPERTY(bool uefiSupported READ uefiSupported CONSTANT)
    Q_PROPERTY(QString installMode READ installMode WRITE setInstallMode NOTIFY installModeChanged)
    Q_PROPERTY(QVariantList disks READ disks NOTIFY disksChanged)
    Q_PROPERTY(QString selectedDisk READ selectedDisk WRITE setSelectedDisk NOTIFY selectedDiskChanged)
    Q_PROPERTY(QVariantList espPartitions READ espPartitions NOTIFY disksChanged)
    Q_PROPERTY(QVariantList rootPartitions READ rootPartitions NOTIFY disksChanged)
    Q_PROPERTY(QString selectedEspPartition READ selectedEspPartition WRITE setSelectedEspPartition NOTIFY selectedEspPartitionChanged)
    Q_PROPERTY(QString selectedRootPartition READ selectedRootPartition WRITE setSelectedRootPartition NOTIFY selectedRootPartitionChanged)
    Q_PROPERTY(bool touchEfiVars READ touchEfiVars WRITE setTouchEfiVars NOTIFY touchEfiVarsChanged)
    Q_PROPERTY(bool targetReady READ targetReady NOTIFY targetReadyChanged)
    Q_PROPERTY(QString installedEspUuid READ installedEspUuid NOTIFY installedEspUuidChanged)
    Q_PROPERTY(bool nvidiaDetected READ nvidiaDetected CONSTANT)
    Q_PROPERTY(QString gpuSummary READ gpuSummary CONSTANT)
    Q_PROPERTY(bool nvidiaEnable READ nvidiaEnable WRITE setNvidiaEnable NOTIFY nvidiaEnableChanged)
    Q_PROPERTY(bool nvidiaOpen READ nvidiaOpen WRITE setNvidiaOpen NOTIFY nvidiaOpenChanged)
    Q_PROPERTY(bool installing READ installing NOTIFY installingChanged)
    Q_PROPERTY(bool installFinished READ installFinished NOTIFY installFinishedChanged)
    Q_PROPERTY(bool installSuccess READ installSuccess NOTIFY installSuccessChanged)
    Q_PROPERTY(int progress READ progress NOTIFY progressChanged)
    Q_PROPERTY(QString statusText READ statusText NOTIFY statusTextChanged)
    Q_PROPERTY(QString errorMessage READ errorMessage NOTIFY errorMessageChanged)
    Q_PROPERTY(QString logs READ logs NOTIFY logsChanged)

public:
    explicit InstallerController(QObject* parent = nullptr);

    [[nodiscard]] QString osName() const { return m_osName; }
    [[nodiscard]] QString wallpaperPath() const { return m_wallpaperPath; }
    [[nodiscard]] bool chinese() const { return m_chinese; }
    void setChinese(bool chinese);

    [[nodiscard]] bool uefiSupported() const { return m_uefiSupported; }
    [[nodiscard]] QString installMode() const { return m_installMode; }
    void setInstallMode(const QString& mode);
    [[nodiscard]] QVariantList disks() const { return m_disks; }
    [[nodiscard]] QString selectedDisk() const { return m_selectedDisk; }
    void setSelectedDisk(const QString& disk);
    [[nodiscard]] QVariantList espPartitions() const { return m_espPartitions; }
    [[nodiscard]] QVariantList rootPartitions() const { return m_rootPartitions; }
    [[nodiscard]] QString selectedEspPartition() const { return m_selectedEspPartition; }
    void setSelectedEspPartition(const QString& part);
    [[nodiscard]] QString selectedRootPartition() const { return m_selectedRootPartition; }
    void setSelectedRootPartition(const QString& part);
    [[nodiscard]] bool touchEfiVars() const { return m_touchEfiVars; }
    void setTouchEfiVars(bool touch);
    [[nodiscard]] bool targetReady() const;
    [[nodiscard]] QString installedEspUuid() const { return m_installedEspUuid; }

    [[nodiscard]] bool nvidiaDetected() const { return m_nvidiaDetected; }
    [[nodiscard]] QString gpuSummary() const { return m_gpuSummary; }
    [[nodiscard]] bool nvidiaEnable() const { return m_nvidiaEnable; }
    void setNvidiaEnable(bool enable);
    [[nodiscard]] bool nvidiaOpen() const { return m_nvidiaOpen; }
    void setNvidiaOpen(bool open);

    [[nodiscard]] bool installing() const { return m_installing; }
    [[nodiscard]] bool installFinished() const { return m_installFinished; }
    [[nodiscard]] bool installSuccess() const { return m_installSuccess; }
    [[nodiscard]] int progress() const { return m_progress; }
    [[nodiscard]] QString statusText() const { return m_statusText; }
    [[nodiscard]] QString errorMessage() const { return m_errorMessage; }
    [[nodiscard]] QString logs() const { return m_logs; }

    Q_INVOKABLE QString trBi(const QString& en, const QString& zh) const;
    Q_INVOKABLE void refreshDisks();
    Q_INVOKABLE void startInstall();
    Q_INVOKABLE void rebootNow();

signals:
    void chineseChanged();
    void installModeChanged();
    void disksChanged();
    void selectedDiskChanged();
    void selectedEspPartitionChanged();
    void selectedRootPartitionChanged();
    void touchEfiVarsChanged();
    void targetReadyChanged();
    void installedEspUuidChanged();
    void nvidiaEnableChanged();
    void nvidiaOpenChanged();
    void installingChanged();
    void installFinishedChanged();
    void installSuccessChanged();
    void progressChanged();
    void statusTextChanged();
    void errorMessageChanged();
    void logsChanged();

private:
    void detectHardware();
    void handleOutputChunk(const QByteArray& chunk);
    QString translateStage(const QString& stage) const;

    QString m_osName;
    QString m_wallpaperPath;
    bool m_chinese = true;
    bool m_uefiSupported = false;
    QString m_installMode = QStringLiteral("whole-disk");
    QVariantList m_disks;
    QString m_selectedDisk;
    QVariantList m_espPartitions;
    QVariantList m_rootPartitions;
    QString m_selectedEspPartition;
    QString m_selectedRootPartition;
    bool m_touchEfiVars = true;
    QString m_installedEspUuid;
    bool m_nvidiaDetected = false;
    QString m_gpuSummary;
    bool m_nvidiaEnable = false;
    bool m_nvidiaOpen = true;
    bool m_installing = false;
    bool m_installFinished = false;
    bool m_installSuccess = false;
    int m_progress = 0;
    QString m_statusStage;
    QString m_statusText;
    QString m_errorMessage;
    QString m_logs;
    QByteArray m_lineBuf;
    QProcess* m_proc = nullptr;
};

} // namespace nadi::setup
