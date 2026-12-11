#include "SyncplayClient.h"
#include <QCoreApplication>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QTimer>
#include <QUuid>
#include <iostream>

// Compiled against the unmodified desktop source; all outputs stay in FLUX-ios.
int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);
    if (argc != 3) return 2;
    QFile fixture(argv[1]); if (!fixture.open(QIODevice::ReadOnly)) return 3;
    const auto input = QJsonDocument::fromJson(fixture.readAll()).object();
    const auto payload = input["payload"].toObject();
    Flux::SyncplayClient desktop, phoneWire;
    bool decoded = false;
    QObject::connect(&desktop, &Flux::SyncplayClient::fluxMessageReceived, &app,
        [&](const QString &sender, const QJsonObject &value) {
            if (sender == "FX_ios_test" && value == payload) decoded = true;
        });
    for (const auto &frame : input["frames"].toArray()) desktop.processIncomingChatForTest("FX_ios_test", frame.toString());
    if (!decoded) { std::cerr << "Desktop rejected Swift chunks\n"; return 4; }
    std::cout << "PASS: unmodified desktop decoded Swift frames\n";
    decoded = false;
    bool desktopReady = false, phoneReady = false, returned = false;
    QJsonArray outbound;
    QJsonObject reply = payload; reply["f"] = "FX_desktop";
    QObject::connect(&desktop, &Flux::SyncplayClient::rawChatSent, &app, [&](const QString &frame) { outbound.append(frame); });
    auto send = [&]() {
        if (!desktopReady || !phoneReady) return;
        for (const auto &frame : input["frames"].toArray()) phoneWire.sendRawChat(frame.toString());
    };
    QObject::connect(&desktop, &Flux::SyncplayClient::joinedRoom, &app, [&]() { desktopReady = true; send(); });
    QObject::connect(&phoneWire, &Flux::SyncplayClient::joinedRoom, &app, [&]() { phoneReady = true; send(); });
    QObject::connect(&desktop, &Flux::SyncplayClient::fluxMessageReceived, &app,
        [&](const QString &sender, const QJsonObject &value) {
            if (sender == "FX_ios_test" && value == payload) desktop.sendFluxMessage(reply);
        });
    QObject::connect(&phoneWire, &Flux::SyncplayClient::fluxMessageReceived, &app,
        [&](const QString &sender, const QJsonObject &value) {
            if (sender != "FX_desktop" || value != reply) return;
            returned = true;
            QFile capture(argv[2]); if (!capture.open(QIODevice::WriteOnly)) { app.exit(5); return; }
            capture.write(QJsonDocument(QJsonObject{{"payload", reply}, {"frames", outbound}}).toJson());
            std::cout << "PASS: verified TLS relay, Swift frames -> desktop -> desktop frames round-trip\n";
            app.quit();
        });
    auto fail = [&](const QString &reason) { std::cerr << reason.toStdString() << "\n"; app.exit(6); };
    QObject::connect(&desktop, &Flux::SyncplayClient::connectionFailed, &app, fail);
    QObject::connect(&phoneWire, &Flux::SyncplayClient::connectionFailed, &app, fail);
    QTimer::singleShot(25000, &app, [&]() { if (!returned) { std::cerr << "Relay round-trip timed out\n"; app.exit(7); } });
    const auto room = "FLUX-iOS-test-" + QUuid::createUuid().toString(QUuid::Id128).left(12);
    desktop.connectToServer("syncplay.pl", 8995, "FX_desktop", room);
    phoneWire.connectToServer("syncplay.pl", 8995, "FX_ios_test", room);
    return app.exec();
}
