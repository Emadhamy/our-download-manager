# خطة المشروع - مدير التحميل الخاص بنا (ODM)

> **سجل التقدم الكامل** (ما تم بالترتيب + القرارات + الخطوات القادمة) موجود
> في [PROGRESS.md](PROGRESS.md) — تلك هي الوثيقة المرجعية الحيّة.
> هذه الخطة تحتفظ بالصورة العامة فقط.

## الحالة الحالية (المراحل 0-5 المكتملة من جانب Rust)

### ما تم إنجازه:
- ✅ هيكّل المشروع (Rust workspace مع 6 crates)
- ✅ odm-core: نماذج البيانات (Download, Segment, Category, Status, إلخ) + presets 4/8/16/32
- ✅ odm-core: الإعدادات والتكوين (AppConfig, load/save TOML)
- ✅ odm-db: طبقة SQLite مع جميع الجداول (downloads, segments, events, settings, categories, queues, history, recommendations)
- ✅ odm-engine: محرك كامل (HTTP/1.1 + HTTP/2 + HTTP/3، FTP/FTPS، اتصالات متعددة متوازية، استكمال، تجزئة، حد سرعة، إعادة محاولة)
- ✅ اختبارات وحدة وتكامل (بما فيها خادم HTTP محلي يدعم Range + اختبار 32 جزء)
- ✅ odm-torrent: دعم BitTorrent عبر librqbit (magnet، .torrent URL/ملف، استكمال، إيقاف/استئناف)
- ✅ odm-debrid: دعم 5 خدمات (Real-Debrid, AllDebrid, Premiumize, TorBox, Mega-Debrid) مع اختبارات ضد خادم وهمي
- ✅ odm-cli: واجهة سطر أوامر كاملة (download, probe, debrid, torrent) مع شريط تقدم واختبارات
- ✅ README.md, LICENSE (GPL-3.0), .gitignore, PROJECT_PLAN.md, ENGINE_API.md

### التقنيات المختارة:
| الطبقة | التقنية | السبب |
|-------|---------|--------|
| المحرك | Rust 1.85+ | أداء، أمان ذاكرة، مثل MDM |
| واجهة المستخدم | Flutter | دعم iOS + Android + سطح مكتب من كود واحد |
| قاعدة البيانات | SQLite (rusqlite) | محلي، سريع، موثوق |
| الشبكة | reqwest + rustls + quinn | HTTP/1.1, HTTP/2, HTTP/3 (QUIC) بدون OpenSSL |
| FTP | suppaftp + rustls | FTP وFTPS نقيّا Rust |
| الربط Rust-Flutter | Flutter Rust Bridge | توليد تلقائي لأكواد الربط |
| الترخيص | GPL-3.0-or-later | مفتوح المصدر مثل MDM |

> ملاحظة: تم استبدال `wreq` بـ `reqwest` لأن `wreq` يعتمد على BoringSSL
> (`btls-sys`) الذي يفشل في التجميع على Termux/Android دون `ANDROID_NDK_HOME`.
> `reqwest` + `rustls` يعطي نفس دعم HTTP/1.1 وHTTP/2 وHTTP/3 مع بناء أنظف.

## المراحل القادمة

### المرحلة 1: إكمال المحرك Rust (مكتملة)
- [x] تنفيذ التحميل المتعدد الاتصالات (multi-connection متوازٍ)
- [x] دعم الاستكمال (resume) مع ملفات .part + ملف حالة الأجزاء
- [x] التحقق من التجزئة (checksum) بعد الانتهاء
- [x] دعم FTP/FTPS
- [x] دعم HTTP/3 (QUIC) مع رجوع تلقائي إلى HTTP/2
- [x] حد السرعة (speed limiter) وإعادة المحاولة التلقائية
- [x] اختبارات الوحدة والتكامل للمحرك
- [ ] التقسيم الديناميكي المتقدم أثناء التحميل (dynamic segmentation)


### المرحلة 4: الطوابير والتشفير (مكتملة ✅)
- [x] طوابير التحميل والجدولة الزمنية (بدء يومي/مرة واحدة + إجراء انتهاء:
      إغلاق/تعليق/إسبات الجهاز + `odm queue run` في الخلفية)
- [x] التشفير المحلي للملفات (AES-256-CTR، اختياري — التحميلات العادية
      لا تُشفَّر أبدًا؛ اسم فريد `file (1).ext` عند التنزيل المكرر)
- [ ] المزامنة السحابية
- [ ] دعم Usenet/NZB و Metalink
- [ ] وضع محمول (USB)
- [ ] ملحق متصفح (WebExtensions)

### المرحلة 5: ربط Rust بـ Flutter — جانب Rust مكتمل ✅
- [x] crate `odm-bridge`: دوال `bridge_*` + DTOs + حالة عامة
      (runtime + engine + db + scheduler) — جاهزة لـ codegen
- [x] توثيق توليد Dart في `crates/odm-bridge/README.md`
- [ ] تشغيل `flutter_rust_bridge_codegen` (يتطلب جهازًا فيه Flutter)
- [ ] اختبار التواصل bidirection من تطبيق Flutter فعلي

### المرحلة 6: واجهة Flutter الأساسية (المستقبل)
⚠️ **ملاحظة مهمة**: لن يتم إضافة أي واجهة حتى توافق على التصميم صراحةً.

- [ ] شاشة قائمة التحميلات الرئيسية
- [ ] شاشة إضافة تحميل جديد (URL + وجهة الحفظ)
- [ ] شاشة الإعدادات (اللغة، المظهر، سرعة التحميل، إلخ)
- [ ] دعم RTL للغة العربية
- [ ] شاشة سجل التحميل والتوصيات الذكية (الميزة 11)

## الأسئلة التي ناقشناها بالفعل (مسجلة):

1. **المنصات**: Windows + Linux + macOS + Android + iOS (جميعها)
2. **واجهة المستخدم**: Flutter
3. **اللغة**: Rust فقط للمحرك
4. **قاعدة البيانات**: SQLite + جدول recommendations للميزة 11
5. **الترخيص**: مفتوح المصدر (GPL-3.0)
6. **الشبكة**: HTTP/1.1 + HTTP/2 + HTTP/3
7. **المتصفح الداخلي**: بدون (نستخدم متصفح النظام)
8. **الفريق**: شخص واحد (أنت) في البداية
9. **تصميم الواجهة**: أسألك قبل إضافة أي واجهة

## ملاحظات هامة:
- لن أضيف أي واجهة مستخدم (UI) حتى توافق على التصميم
- المشروع يبدأ بمطور واحد ويمكن التوسع لاحقاً
- جميع مميزات MDM مضمنة + الميزات 1-11 (تجاوز البند 12)
- نمط العمل: خطوة بخطوة مع موافقتك على كل مرحلة

## هيكل الملفات الحالي:
```
our-download-manager/
├── Cargo.toml (workspace)
├── rust-toolchain.toml
├── README.md
├── LICENSE (GPL-3.0)
├── .gitignore
├── PROJECT_PLAN.md
├── crates/
│   ├── odm-core/
│   │   ├── Cargo.toml
│   │   └── src/
│   │       ├── lib.rs
│   │       ├── models.rs
│   │       └── config.rs
│   ├── odm-engine/
│   │   ├── Cargo.toml
│   │   ├── src/
│   │   │   ├── lib.rs        (Engine, الأحداث، الفحص، الأخطاء)
│   │   │   ├── session.rs    (دورة الحياة، الأجزاء، الاستكمال)
│   │   │   ├── http.rs       (HTTP/1.1, HTTP/2, HTTP/3)
│   │   │   ├── ftp.rs        (FTP/FTPS)
│   │   │   ├── checksum.rs   (MD5/SHA-1/SHA-256/CRC-32)
│   │   │   ├── limiter.rs    (حد السرعة)
│   │   │   └── retry.rs      (إعادة المحاولة)
│   │   ├── tests/
│   │   │   └── http_download.rs
│   ├── odm-db/
│   │   ├── Cargo.toml
│   │   └── src/
│   │       └── lib.rs
│   ├── odm-torrent/
│   │   ├── Cargo.toml
│   │   └── src/
│   │       └── lib.rs (BitTorrent via librqbit)
│   ├── odm-debrid/
│   │   ├── Cargo.toml
│   │   └── src/
│   │       └── lib.rs (5 debrid services)
│   ├── odm-cli/
│   │   ├── Cargo.toml
│   │   └── src/
│   │       └── main.rs (download, probe, debrid, torrent, queue,
│   │                    encrypt, decrypt, password, list)
│   └── odm-bridge/
│       ├── Cargo.toml
│       ├── README.md (خطوات codegen + نمط StreamSink)
│       └── src/
│           ├── lib.rs
│           ├── api.rs   (دوال bridge_*: تحميل/طوابير/تشفير)
│           ├── dto.rs   (أنواع العبور + التحويلات)
│           └── state.rs (runtime + engine + db + scheduler)
├── PROGRESS.md (سجل التقدم الحيّ — المرجع للخطوات تمت/ستتم)
└── mobile/
    ├── flutter_app/      pubspec + lib/main.dart (تهيئة الجسر — بلا واجهة)
    │   └── lib/bridge/   الربط Dart المولَّد (codegen 2.13.0)
    └── frb_smoke/        حزمة Dart صرفة: bin/smoke.dart (اختبار FFI شامل)
```
