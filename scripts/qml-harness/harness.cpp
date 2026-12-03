// Offscreen QQuickView render harness for the whisperbox view.
// Loads the REAL module/qml/Main.qml with a mock `logos` context property that
// serves a fixture snapshot, lets the poll timers fire, then saves a screenshot
// and reports any QML errors. Catches runtime QML errors qmllint cannot.
//
// Build: see render.sh (compiles against the nix-store Qt6 the design system
// was built with).
// Usage: harness <Main.qml> <fixture.json> [out.png]

#include <QGuiApplication>
#include <QQmlEngine>
#include <QQmlContext>
#include <QQmlComponent>
#include <QQuickView>
#include <QQuickItem>
#include <QWindow>
#include <QImage>
#include <QTimer>
#include <QJsonDocument>
#include <QJsonObject>
#include <QFile>
#include <QMessageLogger>
#include <QString>
#include <QVariantList>
#include <QJsonArray>
#include <QJSValue>
// QTest only declares the QWindow mouse helpers when QT_GUI_LIB is defined.
#ifndef QT_GUI_LIB
#define QT_GUI_LIB
#endif
#include <QTest>
#include "qrcodegen.hpp"   // whisperbox_core/src (vendored, MIT)
#include <cstdio>

static int g_qmlErrors = 0;
static bool g_viewError = false;

static void messageHandler(QtMsgType type, const QMessageLogContext &ctx, const QString &msg) {
    QString line = msg;
    if (type == QtWarningMsg || type == QtCriticalMsg || type == QtFatalMsg) {
        // Count real QML/runtime errors (typos, missing types/props, binding loops).
        if (line.contains("is not a type") || line.contains("Cannot assign to non-existent property")
            || line.contains("TypeError") || line.contains("ReferenceError")
            || line.contains("qrc:/") && line.contains("error")) {
            g_qmlErrors++;
        }
    }
    fprintf(stderr, "[%s] %s\n",
            type == QtDebugMsg ? "D" : type == QtInfoMsg ? "I" : type == QtWarningMsg ? "W" : "E",
            line.toUtf8().constData());
}

class MockLogos : public QObject {
    Q_OBJECT
public:
    explicit MockLogos(const QString &fixture, QObject *parent = nullptr)
        : QObject(parent), m_fixture(fixture) {}

    Q_INVOKABLE QString callModule(const QString &mod, const QString &method, const QVariantList &args) {
        // Every call is logged so render.sh can assert the view's call contract
        // (method name + argument count/shape) against the real core API.
        if (method != "snapshot") {
            QStringList a; for (const auto &v : args) a << v.toString();
            fprintf(stderr, "CALL %s %s argc=%d args=%s\n", mod.toUtf8().constData(), method.toUtf8().constData(),
                    (int)args.size(), a.join(" | ").toUtf8().constData());
        }
        if (mod != "whisperbox_core") return "{\"error\":\"unknown module\"}";
        if (method == "snapshot" || method == "status") {
            // WB_STRIP_PRIVATE=1: the snapshot as the 0.5.5 core sends it (no answers, my answers,
            // replies, quiz keys or answer drafts); the view must get them from formDetail
            if (qEnvironmentVariableIsSet("WB_LOCKED")) {   // a passphrase-protected identity, not unlocked (0.5.5, FR-13)
                QJsonObject fx = QJsonDocument::fromJson(m_fixture.toUtf8()).object();
                fx["locked"] = QJsonObject{{"address", "0x1234567890abcdef1234567890abcdef12345678"}};
                fx["identity"] = QJsonValue::Null;
                return QString::fromUtf8(QJsonDocument(fx).toJson(QJsonDocument::Compact));
            }
            if (!qEnvironmentVariableIsSet("WB_STRIP_PRIVATE")) return m_fixture;
            QJsonObject fx = QJsonDocument::fromJson(m_fixture.toUtf8()).object();
            QJsonObject st = fx["state"].toObject(), forms = st["forms"].toObject();
            for (auto it = forms.begin(); it != forms.end(); ++it) {
                QJsonObject f = it.value().toObject();
                for (const char* k : {"myAnswers", "myReplies", "quiz", "answerDraft"}) f.remove(k);
                it.value() = f;
            }
            st["forms"] = forms; fx["state"] = st;
            if (fx["creatorView"].isObject()) {
                QJsonObject cv = fx["creatorView"].toObject(), rs = cv["responses"].toObject();
                for (auto it = rs.begin(); it != rs.end(); ++it) {
                    QJsonArray slim; for (const auto& r : it.value().toArray()) slim.append(QJsonObject{{"confirmed", r.toObject()["confirmed"]}, {"verified", true}});
                    it.value() = slim;
                }
                cv["responses"] = rs; fx["creatorView"] = cv;
            }
            return QString::fromUtf8(QJsonDocument(fx).toJson(QJsonDocument::Compact));
        }
        // Canned mutation responses so click-through paths don't error.
        if (method == "createForm") return "{\"ok\":true,\"formId\":\"form-harness1\",\"event\":{}}";
        if (method == "shareUri") return "{\"ok\":true,\"uri\":\"whisperbox://form?id=" + (args.isEmpty() ? QString() : args[0].toString()) + "\"}";
        if (method == "shareQr") {
            // Real encoder (the core's vendored qrcodegen) so the Canvas renders a
            // scannable code, exactly what whisperbox_core.shareQr returns.
            const QString uri = "whisperbox://form?id=" + (args.isEmpty() ? QString() : args[0].toString());
            const qrcodegen::QrCode qr = qrcodegen::QrCode::encodeText(uri.toUtf8().constData(), qrcodegen::QrCode::Ecc::MEDIUM);
            QString cells;
            for (int y = 0; y < qr.getSize(); y++) for (int x = 0; x < qr.getSize(); x++) cells += qr.getModule(x, y) ? "true," : "false,";
            cells.chop(1);
            return QString("{\"ok\":true,\"n\":%1,\"cells\":[%2]}").arg(qr.getSize()).arg(cells);
        }
        if (method == "formDetail") {
            // the selected form's private parts, from the fixture (the real core keeps them out of
            // the snapshot since 0.5.5; older fixtures still carry them there)
            const QString id = args.isEmpty() ? QString() : args[0].toString();
            const QJsonObject fx = QJsonDocument::fromJson(m_fixture.toUtf8()).object();
            const QJsonObject f = fx["state"].toObject()["forms"].toObject()[id].toObject();
            if (f.isEmpty()) return "{\"ok\":false,\"error\":\"unknown form\"}";
            QJsonObject o{{"ok", true}, {"formId", id}};
            for (const char* k : {"myAnswers", "myReplies", "quiz", "answerDraft"}) if (f.contains(k)) o[k] = f[k];
            const QJsonObject cv = fx["creatorView"].toObject()["responses"].toObject();
            if (cv.contains(id)) o["responses"] = cv[id];
            return QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Compact));
        }
        if (method == "exportCsv") return "{\"ok\":true,\"csv\":\"respondent,q1\\n0xabc,hi\"}";
        if (method == "importFormFile" || method == "importForm") {
            const QString a = args.isEmpty() ? QString() : args[0].toString();
            if (a.startsWith("refused")) return "{\"ok\":false,\"error\":\"that isn't a WhisperBox form file\"}";
            return "{\"ok\":true,\"formId\":\"form-harness1\",\"pending\":false}";
        }
        if (method == "saveDraft") return "{\"ok\":true,\"draftId\":\"draft-harness1\"}";
        return "{\"ok\":true}";
    }

    // The view must use this (non-blocking) path; answered on the next event-loop turn,
    // like the real host.
    Q_INVOKABLE void callModuleAsync(const QString &mod, const QString &method, const QVariantList &args, const QJSValue &cb, int timeoutMs = 0) {
        Q_UNUSED(timeoutMs);
        const QString r = callModule(mod, method, args);
        QJSValue c = cb;
        QTimer::singleShot(0, this, [c, r]() mutable { if (c.isCallable()) c.call({QJSValue(r)}); });
    }
    Q_INVOKABLE void onModuleEvent(const QString &mod, const QString &ev) {}
    // intents: the view answers a request with respond(requestId, ok, data, error)
    Q_INVOKABLE void respond(const QString &rid, bool ok, const QVariant &data, const QString &err) {
        const QVariant v = data.canConvert<QJSValue>() && data.userType() == qMetaTypeId<QJSValue>() ? data.value<QJSValue>().toVariant() : data;
        fprintf(stderr, "RESPOND %s %d %s %s\n", rid.toUtf8().constData(), ok ? 1 : 0,
                QJsonDocument::fromVariant(v).toJson(QJsonDocument::Compact).constData(), err.toUtf8().constData());
    }

signals:
    void moduleEventReceived(const QString &mod, const QString &ev, const QString &data);
    void intentRequested(const QString &requestId, const QString &intent, const QVariantMap &params, const QString &requesterName);

private:
    QString m_fixture;
};

#include "harness.moc"

int main(int argc, char **argv) {
    qputenv("QT_QPA_PLATFORM", "offscreen");
    qputenv("QT_QUICK_BACKEND", "software");
    QGuiApplication app(argc, argv);
    qInstallMessageHandler(messageHandler);

    if (argc < 3) {
        fprintf(stderr, "usage: harness <Main.qml> <fixture.json> [out.png]\n");
        return 2;
    }
    QFile fx(argv[2]);
    if (!fx.open(QIODevice::ReadOnly)) {
        fprintf(stderr, "cannot open fixture %s\n", argv[2]);
        return 2;
    }
    QString fixture = QString::fromUtf8(fx.readAll());

    QQuickView view;
    view.setResizeMode(QQuickView::SizeRootObjectToView);
    view.resize(1280, qEnvironmentVariableIsSet("WB_H") ? qEnvironmentVariableIntValue("WB_H") : 800);   // WB_H: taller renders

    // NOTE: QQuickView owns its OWN QQmlEngine — context properties must be set
    // on view.engine(), not a separate engine, or the component never sees them.
    auto *logos = new MockLogos(fixture, &view);
    view.engine()->rootContext()->setContextProperty("logos", logos);

    QObject::connect(&view, &QQuickView::statusChanged, [](QQuickView::Status s) {
        if (s == QQuickView::Error) {
            g_viewError = true;
            fprintf(stderr, "RENDER FAIL: view status Error\n");
        }
    });
    view.setSource(QUrl::fromLocalFile(argv[1]));
    view.show();   // offscreen: still triggers proper exposure + scene-graph frames
    QTimer::singleShot(1000, [&view] {
        QQuickItem *r = view.rootObject();
        fprintf(stderr, "DEBUG: view=%dx%d root=%s w=%.0f h=%.0f\n",
                (int)view.width(), (int)view.height(), r ? "ok" : "null",
                r ? r->width() : -1, r ? r->height() : -1);
    });

    // WB_PROPS='{"selectedId":"form-x","showCreate":true}' sets root properties;
    // WB_INVOKE="fnA,fnB" then calls root QML functions in order (no args).
    QTimer::singleShot(600, [&view] {
        QQuickItem *r = view.rootObject(); if (!r) return;
        const QByteArray props = qgetenv("WB_PROPS");
        if (!props.isEmpty()) {
            const QJsonObject o = QJsonDocument::fromJson(props).object();
            for (auto it = o.begin(); it != o.end(); ++it)
                if (!r->setProperty(it.key().toUtf8().constData(), it.value().toVariant()))
                    { fprintf(stderr, "[E] WB_PROPS: no property %s\n", it.key().toUtf8().constData()); g_qmlErrors++; }
        }
        const QByteArray inv = qgetenv("WB_INVOKE");
        for (const QByteArray &fn : inv.split(',')) {
            if (fn.trimmed().isEmpty()) continue;
            if (!QMetaObject::invokeMethod(r, fn.trimmed().constData()))
                { fprintf(stderr, "[E] WB_INVOKE: no function %s\n", fn.constData()); g_qmlErrors++; }
        }
    });

    // WB_INTENT="intent;{params json}": an app's request arrives (as Basecamp delivers it) at 1.2 s;
    // WB_LATE_INVOKE="fnA,fnB": root functions called at 2.8 s (e.g. answering a prompt the intent raised)
    if (!qgetenv("WB_INTENT").isEmpty()) {
        QTimer::singleShot(1200, [logos] {
            const QByteArray spec = qgetenv("WB_INTENT"); const int cut = spec.indexOf(';');
            const QString intent = QString::fromUtf8(cut < 0 ? spec : spec.left(cut));
            const QVariantMap params = cut < 0 ? QVariantMap() : QJsonDocument::fromJson(spec.mid(cut + 1)).object().toVariantMap();
            emit logos->intentRequested("req-h1", intent, params, "basecamp_voice");
        });
    }
    QTimer::singleShot(2800, [&view] {
        QQuickItem *r = view.rootObject(); if (!r) return;
        for (const QByteArray &fn : qgetenv("WB_LATE_INVOKE").split(',')) {
            if (fn.trimmed().isEmpty()) continue;
            if (!QMetaObject::invokeMethod(r, fn.trimmed().constData())) { fprintf(stderr, "[E] WB_LATE_INVOKE: no function %s\n", fn.constData()); g_qmlErrors++; }
        }
    });

    // WB_CLICKS="x,y;x,y" real mouse clicks (window coords), 400 ms apart, after
    // WB_PROPS/WB_INVOKE - exercises the actual delegates/handlers, not just functions.
    {
        const QList<QByteArray> clicks = qgetenv("WB_CLICKS").split(';');
        int t = 1000;
        for (const QByteArray &c : clicks) {
            const QList<QByteArray> xy = c.split(',');
            if (xy.size() != 2) continue;
            const QPointF p(xy[0].toDouble(), xy[1].toDouble());
            // QTest goes through the platform input path (hand-built QMouseEvents
            // via sendEvent are not delivered to MouseAreas on Qt 6.9 offscreen).
            QTimer::singleShot(t, [&view, p] { QTest::mouseClick(&view, Qt::LeftButton, Qt::NoModifier, p.toPoint()); });
            t += 400;
        }
    }
    // WB_DUMP="propA,propB": print root properties as JSON at the end (DUMP <name> <json>).
    QTimer::singleShot(4300, [&view] {
        QQuickItem *r = view.rootObject(); if (!r) return;
        for (const QByteArray &n : qgetenv("WB_DUMP").split(',')) {
            if (n.isEmpty()) continue;
            // var properties arrive as QJSValue; plain string/int/bool properties as themselves
            const QVariant raw = r->property(n.constData());
            const QJsonValue v = QJsonValue::fromVariant(raw.canConvert<QJSValue>() && raw.userType() == qMetaTypeId<QJSValue>()
                                                         ? raw.value<QJSValue>().toVariant() : raw);
            const QByteArray j = v.isArray() ? QJsonDocument(v.toArray()).toJson(QJsonDocument::Compact)
                               : v.isObject() ? QJsonDocument(v.toObject()).toJson(QJsonDocument::Compact)
                               : QJsonDocument(QJsonArray{v}).toJson(QJsonDocument::Compact);
            fprintf(stderr, "DUMP %s %s\n", n.constData(), j.constData());
        }
    });

    // Let the 2.5s poll + Qt.callLater deferrals run, then screenshot.
    QString outPath = argc > 3 ? QString::fromLocal8Bit(argv[3]) : QString();
    QTimer::singleShot(4500, [&view, &outPath] {
        if (!outPath.isEmpty()) view.grabWindow().save(outPath);
        bool ok = (g_qmlErrors == 0) && !g_viewError;
        fprintf(stderr, "RENDER %s: qmlErrors=%d viewError=%d\n", ok ? "OK" : "FAIL", g_qmlErrors, (int)g_viewError);
        QGuiApplication::exit(ok ? 0 : 1);
    });
    QTimer::singleShot(20000, [] {
        fprintf(stderr, "RENDER TIMEOUT\n");
        QGuiApplication::exit(3);
    });

    return app.exec();
}
