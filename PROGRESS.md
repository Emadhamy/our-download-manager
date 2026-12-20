# سجل تقدم المشروع — Our Download Manager (ODM)

> وثيقة "الذاكرة الحية": تسجل كل ما تم إنجازه بالترتيب الزمني، والقرارات
> المتخذة، والخطوات القادمة. تُحدَّث بعد كل مرحلة إنجاز.
>
> آخر تحديث: 2026-12-20 (المرحلة 10.3 تحديث 21 — تهيئة Git ورفع المشروع على GitHub العام + تحديث 20: «العلامة العائمة» لسطح المكتب عبر `multiview_desktop` + تحديث 19: تنقية مشروع أندرويد وتصغير APK من 70.5MB إلى 36.1MB وأيقونة تكيّفية)

---

## 1) هوية المشروع

| البند | القيمة |
|-------|--------|
| الاسم | **Our Download Manager** — الاختصار **ODM** |
| الترخيص | GPL-3.0-or-later (مفتوح المصدر، مثل MDM المرجعي) |
| المنصات | Windows + Linux + macOS + Android + iOS |
| المحرك | Rust فقط (workspace من 7 crates) |
| الواجهة (مستقبلاً) | Flutter — **لن تُضاف أي واجهة قبل الموافقة الصريحة على التصميم** |
| الشبكة | HTTP/1.1 + HTTP/2 + HTTP/3 (QUIC) + FTP/FTPS — rustls نقيًا بدون OpenSSL |
| قاعدة البيانات | SQLite عبر rusqlite (محلي، WAL) |
| الربط مع Flutter | Flutter Rust Bridge (طبقة Rust جاهزة — انظر المرحلة 5) |

**سبب استبدال `wreq` بـ `reqwest`:** `wreq` يعتمد على BoringSSL
(`btls-sys`) الذي يفشل في التجميع على Termux/Android دون `ANDROID_NDK_HOME`.
`reqwest` + `rustls` + `quinn` يعطي نفس دعم HTTP/1.1 وHTTP/2 وHTTP/3 ببناء أنظف.

---

## 2) هيكل المشروع الحالي

```
our-download-manager/
├── Cargo.toml            (workspace — 7 أعضاء)
├── rust-toolchain.toml
├── .cargo/config.toml    (cfg reqwest_unstable لـ HTTP/3)
├── README.md / LICENSE / PROJECT_PLAN.md / ENGINE_API.md / PROGRESS.md
├── crates/
│   ├── odm-core/         النماذج + الإعدادات (TOML) + presets الاتصالات 4/8/16/32
│   ├── odm-db/           SQLite: downloads, segments, events, settings,
│   │                     categories, queues, queue_items, history, recommendations
│   ├── odm-engine/       المحرك الكامل:
│   │   ├── lib.rs        Engine/API العام، الأحداث، الفحص (probe)، الأخطاء
│   │   ├── session.rs    دورة الحياة، الأجزاء، الاستكمال، التسمية الفريدة
│   │   ├── http.rs       HTTP/1.1+2+3 — اتصال مفرد أو أجزاء متوازية
│   │   ├── ftp.rs        FTP/FTPS (AUTH TLS، استكمال REST)
│   │   ├── checksum.rs   MD5/SHA-1/SHA-256/CRC-32 (تدفقي)
│   │   ├── limiter.rs    حد السرعة (دلو رموز مشترك)
│   │   ├── retry.rs      إعادة المحاولة (تراجع أسي + Retry-After)
│   │   ├── queue.rs      مجدوِل الطوابير (جدولة + إجراء انتهاء + إيقاف الجهاز)
│   │   └── crypto.rs     تشفير AES-256-CTR محلي (اختياري — انظر القسم 5)
│   ├── odm-torrent/      BitTorrent عبر librqbit (magnet/.torrent/استكمال)
│   ├── odm-debrid/       5 خدمات: Real-Debrid, AllDebrid, Premiumize, TorBox, Mega-Debrid
│   ├── odm-cli/          واجهة الأوامر `odm` (انظر القسم 4)
│   └── odm-bridge/       طبقة Flutter Rust Bridge
│       ├── api.rs / dto.rs / conv.rs / state.rs
│       └── frb_generated.rs (مولَّد — يُصرَّف نظيفًا)
└── mobile/
    ├── flutter_app/      pubspec + lib/main.dart (تهيئة الجسر، بلا واجهة)
    │   └── lib/bridge/   الربط Dart المولَّد (api/dto/frb_generated/freezed)
    └── frb_smoke/        حزمة Dart صرفة: bin/smoke.dart (اختبار دخان FFI)
```

---

## 3) المراحل المنجزة (بالترتيب الزمني)

### المرحلة 0 — التأسيس ✅
- هيكل workspace، README، LICENSE (GPL-3.0)، .gitignore، rust-toolchain.
- `odm-core`: نماذج Download/Segment/Category/Status/Event + AppConfig (TOML).
- `odm-db`: كل الجداول التسعة + CRUD.

### المرحلة 1 — المحرك الكامل ✅
- تحميل متعدد الاتصالات **بأجزاء متوازية حقيقية** (مهمة tokio لكل جزء،
  مؤشرات ذرية، ملف حالة `.part.state` للاستكمال).
- **presets الاتصالات: 4 / 8 / 16 / 32** (طلب صريح من المستخدم) + قيم مخصصة.
- استكمال من `.part` (مفرد) وملف الحالة (متعدد) — يتعافى من الإيقاف/الإلغاء.
- HTTP/3 (QUIC): فحص أولي بمهلة 3 ثوانٍ ثم رجوع تلقائي لـ HTTP/1.1+2.
- FTP/FTPS عبر suppaftp + rustls (REST للاستكمال).
- تجزئة MD5/SHA-1/SHA-256/CRC-32 بعد الانتهاء (فشل = لا ملف نهائي، يبقى .part).
- حد سرعة (دلو رموز) + إعادة محاولة (تراجع أسي، أكواد 408/425/429/5xx،
  احترام Retry-After).
- **التسمية الفريدة عند التنزيل المكرر**: `file.ext` → `file (1).ext` →
  `file (2).ext` ... (لا استبدال أبدًا) — مطلوبة من المستخدم ومختبَرة.
- اختبارات: وحدات + تكامل مع خادم HTTP محلي يدعم Range (بما فيها اختبار
  **32 جزءًا متوازيًا** على ملف 33 MiB).

### المرحلة 2 — الهوية المستقلة (odm) ✅
- إعادة تسمية شاملة من `mdm-*` (اسم المشروع المرجعي MDM) إلى `odm-*`:
  المجلدات، الحزم، الاستيرادات، التوثيق، وأصبح اسم الـ binary هو `odm`.
- المشروع الآن له هويته الخاصة: **Our Download Manager / ODM**.

### المرحلة 3 — Torrent + Debrid + CLI (أولاً) ✅
- `odm-torrent`: librqbit (rust-tls، بدون OpenSSL) — magnet، .torrent عبر
  http(s)، ملف محلي، إيقاف/استئناف/حذف، إحصائيات.
- `odm-debrid`: عميل موحّد للخدمات الخمس (unrestrict → رابط مباشر) + أخطاء
  غنية + اختبارات ضد خادم وهمي يسجل الطلبات.
- `odm-cli`: أوامر download / probe / debrid / torrent مع أشرطة تقدم.

### المرحلة 4 — CLI موسّع + طوابير + تشفير ✅
- **الطوابير ( Queues )** في المحرك وقاعدة البيانات وCLI:
  - `odm queue create <name> [-m N] [--at HH:MM | --once "YYYY-MM-DD HH:MM"]
    [--on-finish none|shutdown|sleep|hibernate|exit_app] [--startup]`
  - `odm queue add / rm-item / rm / list / start / stop`
  - `odm queue run` — يشغّل المجدوِل في الخلفية حتى Ctrl-C (إيقاف رشيق).
  - إجراء الانتهاء: **إيقاف/تعليق/إسبات الجهاز أو إغلاق التطبيق** بعد انتهاء
    كل عناصر الطابور (طلب المستخدم: "إغلاق الكمبيوتر بعد انتهاء التحميل").
- **التشفير المحلي AES-256** (طلب المستخدم: "تشفير خاص للتطبيق"):
  - AES-256-CTR + اشتقاق مفتاح من كلمة المرور (SHA-256 مكرر 100k مرة + ملح).
  - `odm password set/check/status` — كلمة مرور مخفية (rpassword)،
    تخزين **الملح + verifier** في القاعدة (كلمة المرور لا تلمس القرص أبدًا).
  - `odm encrypt / decrypt` مع `--remove` — ومصادر كلمة مرور متعددة
    (علم/ملف/متغير بيئة ODM_ENCRYPTION_PASSWORD/طلب تفاعلي).
  - **الأمان:** التشفير **اختياري بالكامل** — التحميلات العادية لا تُشفَّر
    أبدًا تلقائيًا (انظر القسم 5).
- `odm list` — كل التحميلات من القاعدة (معرّف، حالة، تقدم، حجم، اسم).
- `odm download` يطبع معرّف التحميل فورًا (لاستخدامه مع الطوابير).
- حذف `odm-cli/src/lib.rs` Placeholder — الحزمة أصبحت binary فقط.

### المرحلة 5 — طبقة Flutter Rust Bridge (جانب Rust) ✅
- crate جديد **`odm-bridge`** يجمع كل شيء في واجهة واحدة لـ Flutter:
  - `dto.rs`: أنواع عبور boundaries بسيطة (String/أعداد/Option/Vec/enum) —
    **تعريفات أنواع فقط** (المولّد يفحص الـ impl methods أيضًا).
  - `conv.rs`: كل التحويلات التي تلمس أنواع المحرك (خارج فحص المولّد).
  - `state.rs`: حالة عامة (tokio runtime + Engine + Database + scheduler).
  - `api.rs`: دوال `bridge_*` — تحميل/طوابير/تشفير/فحص.
  - `bridge_init(db_path, start_scheduler)` — **تشغيل المجدوِل تلقائيًا عند
    بدء التطبيق** (طلب المستخدم).
- 5 اختبارات DTO ناجحة.

### المرحلة 5ب — ربط Dart الفعلي (codegen + اختبار) ✅
ما تم على هذا الجهاز:
- **تنصيب Dart SDK 3.14.4** (linux-arm64/glibc) وتشغيله عبر محمّل glibc:
  - عمل فني مسجّل: `Platform.resolvedExecutable` كان يرجع مسار المحمّل
    فيفشل build_runner — الحل: رمज़ symbolic link قصير
    `/data/user/0/ai.antigem/l` → محمّل glibc + **ترميز PT_INTERP** في كل
    ثنائيات SDK (dart، dartaotruntime، gen_snapshot، dartvm، …) ليشير إليه،
    مع `LD_LIBRARY_PATH` داخل غلاف `~/tools/dart`.
- **توليد الربط فعليًا** بـ `flutter_rust_bridge_codegen 2.13.0`
  (أمر كامل موثّق في `crates/odm-bridge/README.md`):
  - `crates/odm-bridge/src/frb_generated.rs` (146KB) — يُصرَّف نظيفًا.
  - `mobile/frb_smoke/lib/` (حزمة Dart صرفة): api.dart، dto.dart،
    frb_generated*.dart + `dto.freezed.dart` (عبر build_runner).
  - `dart analyze`: **No issues found**.
- **`mobile/flutter_app`**: pubspec + `lib/bridge/` (نسخة من المولَّد) +
  `lib/main.dart` — تهيئة الجسر فقط (تحميل المكتبة + `OdmBridge.init` +
  `bridgeInit(startScheduler: true)`) **بدون أي واجهة** التزامًا بالقاعدة.
- **`mobile/frb_smoke/bin/smoke.dart`**: اختبار دخان شامل (init → presets →
  probe → تحميل 8 اتصالات من خادم محلي مع Range → مراقبة التقدم → تحقق
  بايت-ببايت → دورة حياة الطوابير → التشفير + رفض كلمة مرور خاطئة).

### المرحلة 5ج — الاختبار الحيّ FFI على هذا الجهاز ✅ (نجاح كامل)
التحدي: toolchain rust هنا **لأندرويد (Bionic) فقط** (وبني من source
tarball فيرفض rust-std الرسمي — E0514) بينما Dart SDK هنا **glibc** —
مكتبة Bionic لا يمكن أن تحمّلها glibc Dart. المحاولات والحلول:
1. ❌ هجين: rustc المضيف + gcc الحاوية كـ linker — فشل: الـ build scripts
   المترجمة لـ linux-gnu لا تُنفَّذ مباشرة على المضيف أندرويد.
2. ✅ **الحل الناجح**: toolchain rust الرسمي (rustc+cargo+std 1.100.1
   glibc) يُثبَّت **داخل حاوية proot Ubuntu 24.04** (`/opt/rust`)، والبناء
   كله داخلها عبر `scripts/build-gnu.sh` → `target-gnu/debug/libodm_bridge.so`
   بمواصفات glibc تُحمَّل في Dart بنجاح.
   - تفاصيل مثبَّتة: `libgcc_s.so.1` من الحاوية → مجلد glibc على المضيف،
     ورابط `cc`→`gcc` داخل الحاوية، و`LD_LIBRARY_PATH` في غلاف `~/tools/dart`.
3. 🐛 أول تشغيل كشف خطأً برمجياً حقيقياً: `block_on` داخل دوال async
   (FRB يشغّلها على tokio executor خاص به) → panic "runtime within runtime".
   الإصلاح: `run_on_runtime_async` (spawn + oneshot channel — بلا blocking).

**النتيجة النهائية (2026-12-17): `ALL SMOKE TESTS PASSED` — 32/32 فحصًا:**
init → version → presets [4,8,16,32] → probe → تحميل حقيقي 24 MiB بـ 8
اتصالات من خادم محلي → مراقبة التقدم 0→100% → **تطابق بايت-ببايت** →
تنظيف `.part` → **الأحداث الحية `StreamSink`**: 60 حدث تقدم + حدث
إكمال (monotonic + كلها للتحميل نفسه) → دورة حياة الطوابير كاملة
(إنشاء/إضافة/رفض التكرار/إزالة) → التشفير كاملاً (تعيين كلمة مرور/صح/
خطأ/تشفير/فك/عدم تسريب النص الواضح/الملف الأصلي لا يُمس عند الخطأ).

### المرحلة 5د — الأحداث الحية StreamSink<BridgeEvent> ✅
- `bridge_subscribe_events(id, sink)` في api.rs: دالة **sync** تنطلق منها
  خلية خلفية (`std::thread`) تعمل `run_blocking` على runtime المحرك —
  لأن FRB يشغّل الدوال async على tokio executor خاصه و`block_on` هناك
  panic ("runtime within runtime") — هذا خطأ برمجياً حقيقياً كشفه
  الاختبار وأُصلح بنمط spawn+oneshot (`run_on_runtime_async`) للدوال
  async و`thread`+`block_on` للستريم.
- التوليد أعاد إنتاج الربط: Dart يستقبل `Stream<BridgeEvent>`
  (sealed class مع freezed: `BridgeEvent_Progress` إلخ).
- الخادم في اختبار smoke صار **مُخمِّد السرعة** (throttled: 64KB chunks +
  35ms) لأن تحميل 24MiB على loopback ينتهي في ~200ms قبل أول tick
  للتقارير (250ms).
- كل شيء مُعاد البناء: `frb_generated.rs` + `libodm_bridge.so` (glibc)
  + `flutter_app/lib/bridge/` — و81 اختبار Rust + clippy نظيف.

### المرحلة 6 — تطبيق Flutter الحقيقي + بناء APK ناجح ✅ (2026-12-17)
البيئة (اكتُشفت داخل حاوية proot Ubuntu 24.04):
- Flutter **3.50.3** (Dart 3.14.3) في `/root/tools/flutter` — مثبّت وجاهز
  (bin/cache مكتمل).
- JDK **21** (arm64) + Android SDK كامل (build-tools 36/37، platforms
  android-36/37، NDK 28.2) في `/root/android-sdk`.
- الأداة `adev-bin` + `node` + أدوات أخرى في `/root/tools`.

ما بُني:
- `mobile/flutter_app`: هيكل تطبيق كامل (`flutter create . --platforms=android
  --org com.odm --project-name odm_app`) + pubspec (flutter_rust_bridge
  2.13.0 + freezed_annotation + freezed/build_runner للتوليد) +
  `lib/main.dart` (تهيئة الجسر فقط — **بلا واجهة** التزامًا بالقاعدة) +
  `lib/bridge/` (الربط المولَّد).
- محرك Rust (Bionic/arm64 release، مُقتطع إلى **9.35 MB**) داخل
  `jniLibs/arm64-v8a/libodm_bridge.so`.
- **`app-debug.apk` = 71.8 MB — بُني بنجاح** وتم التحقق منه:
  `package: com.odm.odm_app` · `launchable-activity: MainActivity` ·
  `native-code: arm64-v8a` · يتضمن: libodm_bridge.so + libflutter.so.

سلسلة الحلول التقنية (موثقة في `mobile/flutter_app/README.md`):
1. `TMPDIR` من المضيف يكسر flutter داخل الحاوية → ضبط `/tmp`.
2. نقص freezed_annotation في pubspec التطبيق → أخطاء "Not a constant
   expression" → أُضيفت الحزم (freezed_annotation + freezed + build_runner).
3. أدوات build-tools x86-64 لا تعمل على arm64، ومكتبات Bionic لا تعمل داخل
   ضيف glibc (proot يكسر `/system/bin/linker64`) → الحل:
   `qemu-user-static` + مكتبات amd64 (libc6/libgcc-s1 مستخرجة من .deb يدويًا
   لأن dpkg معطوب داخل proot) + أغلفة shell لكل من aapt2/zipalign.
4. إعداد البيئة السابق `android.aapt2FromMavenOverride` كان يشير إلى aapt2
   الـ Bionic → أُعيد توجيهه إلى غلاف qemu
   (`/root/android-sdk/build-tools/37.0.0/aapt2`).
5. `scripts/build-apk.sh`: سكربت قابل للتكرار (release build → strip →
   jniLibs → flutter build apk) — إعادة البناء كلها أمر واحد.

### المرحلة 7 — تصميم الواجهة «الزجاج السائل» + الموافقة ✅ (2026-12-17)
المخرجات في `design/`:
- `DESIGN_PROPOSAL.md`: الهوية الكاملة (زجاج سائل + شفق قطبي أزرق→سماوي/
  بنفسجي على كحلي `#0B0E14`، squircle، أشرطة سائلة، أنيميشن spring،
  ثيمات داكن/فاتح + 4 خلفيات، خطوط Inter/Cairo، RTL كامل) + 7 شاشات
  (التحميلات، إضافة، الطوابير، السجل/التوصيات، الإعدادات، التفاصيل،
  **العلامة العائمة**) + مشاركة أندرويد + وعد «لا فقير» في الإعدادات.
- `concept-preview.html`: نموذج حي متحرك للموافقة عليه (سطح المكتب +
  الهاتف، تبديل ثيم، **الحبة العائمة فوق الفيديو**، **ورقة المشاركة**
  على الهاتف) — بديل المعاينة الثابتة (مولّد الصور غير متاح: اعتماد).
- `FEATURE_MATRIX.md`: حصر 84 وثيقة MDM → كل ability إمّا ✅ في المحرك
  أو 🔶 مخطوطة للواجهة (12 صفحة إعدادات + فيديو/تورنت/ديبريد/معارض/
  link-grabber/remote/aria2/MCP...) — ولا شيء يُحذف.

**قرار تصميمي جوهري (سجل الموافقات):**
- **«العلامة العائمة» = للأنظمة الثلاثة فقط (ويندوز/لينكس/ماك)** — حبة
  زجاجية always-on-top **فوق الفيديو** (خارج التطبيق).
- **أندرويد: لا حبة عائمة داخل التطبيق** (النظام لا يسمح بالطبقات
  العائمة فوق الفيديو) — بدلها **نظام المشاركة** الذي يظهر في **أي
  متصفح يشغل فيديو** (`receive_share_intents` + `share_plus`).
- **الموافقة النهائية على الهوية — 2026-12-17** («حلوة جميلة وتم
  الموافقة») — التصميم نهائي، ولا بقي أي بند معلّق.

### المرحلة 8 — نظام التصميم (Flutter theme) + تطبيق أولي ✅ (2026-12-17)
**ملاحظة تنفيذ حاسمة من المستخدم**: الشفافية **قوية جدًا** — الأسطح
شفافة بوضوح (الخلفية تمر من خلالها) **وبلور شبه معدوم** (sigma = 0
افتراضيًا) — **لا** مظهر «زجاج مطحب/فروستي». التفريق بين المستويات
بالتعتيم/اللون لا بالـ blur. (سُجّل في `DESIGN_PROPOSAL.md` §3 + قرار 18.)

بُني في `mobile/flutter_app/lib/`:
- `theme/odm_colors.dart` — لوحة الألوان (داكن/فاتح، accent أزرق→سماوي،
  حالات التنزيل، ألوان التصنيفات).
- `theme/odm_glass.dart` — **نظام الشفافية**: `OdmGlassSurface` /
  `OdmGlassLevel` (subtle/regular/strong) بتعتيم منخفض جدًا (4–9% داكن)
  + حدود عاكسة رقيقة + `blurSigma = 0` افتراضيًا.
- `theme/odm_motion.dart` — منحنيات spring + `OdmEntrance` (ظهور متدرج).
- `theme/odm_progress.dart` — **شريط التقدم السائل** (تدرج متدفق + sheen).
- `theme/odm_shapes.dart` — زوايا موحّدة + `SquircleClipper` (superellipse).
- `theme/odm_typography.dart` — خط افتراضي + fallback (Inter/Cairo) + RTL.
- `theme/odm_aurora.dart` — **الشفق المتحرك** (CustomPaint، 3 blobs).
- `theme/odm_theme.dart` — `OdmTheme.dark/light` + `OdmThemeX` على Context.
- `theme/theme.dart` — barrel (استيراد واحد).
- `app.dart` — `OdmApp` (MaterialApp + theme + **locale عربي/RTL** +
  delegates الترجمة).
- `preview/design_system_preview.dart` — معاينة حيّة (بطاقات + شريط سائل
  + segmented 4/8/16/32 + أزرار + تبديل ثيم) — **بلا محرك** (للعرض).
- `main.dart` — الآن يشغّل `runApp(OdmApp())` بعد تهيئة الجسر (best-effort:
  إن غاب الـ .so تعمل الواجهة وحدها).

**ترقية toolchain (Flutter 3.50.3)**: `package:flutter/material.dart` صار
**مُهمَلًا** لصالح `package:material_ui/material_ui.dart` (البديل الرسمي
— يصدّر widgets + كل المكوّنات). حُوّل كل الكود، وأُضيف
`material_ui: ^1.14.0`. الترجمة: `GlobalMaterialLocalizations.delegates`
من material_ui (يجمع Cupertino+Material+Widgets) — تفاديًا لتعارض
`flutter_localizations`. كل الاعتماديات من الـ pub cache (بلا شبكة).

**التحقق**: `flutter analyze lib` → **0 مشاكل (exit 0)**. `flutter pub get`
ناجح دون شبكة. **APK بُني بنجاح** (`app-debug.apk` = 96.7 MB، `material_ui`
+ الترجمات رفعتوه من 71.8) و**ثُبّت على هاتف حقيقي** — نظام التصميم ظهر
كما صُمّم: الشفق الخلفي، زجاج شفاف (بدون بلور)، RTL عربي، شريط سائل،
segmented 4/8/16/32، ومبدّل الثيم. (المرحلة 8 مُتحقَّق منها على جهاز فعلي.)

### المرحلة 9 (الدفعة 1) — الشاشة الرئيسية: تنزيلات حقيقية ✅ (2026-12-17)
التطبيق بدأ **يحمّل فعلًا** (مربوط بمحرك Rust عبر الجسر):
- `data/odm_storage.dart` — مجلد الحفظ عبر MethodChannel أصلي
  (`odm.app/storage`) لأن `path_provider` غير متاح دون شبكة.
- `data/downloads_controller.dart` — `ChangeNotifier`: يقرأ القائمة من
  `bridgeGetDownloads`، يحدّثها كل 1.2s أثناء وجود تنزيل نشط، يحسب السرعة
  من فرق `downloaded`، ويوفّر start/pause/resume/cancel.
- `widgets/download_card.dart` — بطاقة زجاجية: أيقونة النوع، الاسم، الحالة
  + السرعة + الحجم، الشريط السائل، شارة الاتصالات، أزرار السياق
  (إيقاف/استئناف/إلغاء).
- `screens/downloads_screen.dart` — الشاشة الرئيسية: شفق + رأس + شريط
  إحصاء (نشط/سرعة كليّة) + القائمة + حالة فارغة أنيقة + FAB مضاف.
- `screens/add_download_sheet.dart` — ورقة زجاجية: الرابط + الاسم +
  presets 4/8/16/32 + التصنيف + «نزّل الآن» (يبدأ تحميلًا حقيقيًا).
- `app.dart` — `home` صار الشاشة الحقيقية + المتحكم؛ المعاينة البصرية
  بقيت في `lib/preview/` مرجعًا.
- **أصليًا**: `MainActivity.kt` (MethodChannel لمجلد الحفظ) +
  `AndroidManifest.xml` (إذن `INTERNET` + `ACCESS_NETWORK_STATE` لبناء
  release سليم).

**التحقق**: `flutter analyze lib` → **0 مشاكل (exit 0)**. **APK جديد بُني
بنجاح** (`app-debug.apk` = 96.8 MB، gradle 91s) ويتضمن التنزيلات الحقيقية
+ MethodChannel + إذن INTERNET.

**عطل حقيقي اكتُشف على الجهاز وأُصلح (2026-12-17)**: أول تثبيت على هاتف
حقيقي أظهر «المحرك غير متاح» + «فشل البدء: Instance of BridgeError».
التشخيص:
1. **الجذر — مسار قاعدة البيانات**: `state::default_db_path()` يعتمد على
   `dirs::data_dir()` وهي **`None` على أندرويد** ⇒ يسقط على `.` (جذر `/`
   غير القابل للكتابة) ⇒ `bridgeInit` يفشل. **الإصلاح**: التطبيق يمرّر
   `dbPath` صريحًا من مجلد التطبيق الداخلي writable عبر
   `OdmStorage.appDataDir()` (MethodChannel `getAppDataDir` → `filesDir`).
2. **رسالة الخطأ غير مفيدة**: `BridgeError` بلا `toString()` ⇒ «Instance
   of...». **الإصلاح**: `utils/errors.dart::describeError()` يستخرج
   `.message` الحقيقي، ويظهر في المتحكم/الورقة/الشاشة (بدل النص العام).
3. **رابط يوتيوب**: محرك ODM حمّال HTTP عام — استخراج فيديو يوتيوب يحتاج
   مرحلة yt-dlp (لاحقة). **أُضيفت حماية ودّية** في ورقة الإضافة: روابط
   مواقع الفيديو (يوتيوب / Dailymotion / Vimeo) تعرض رسالة «مدعومة في
   مرحلة قريبة — استخدم رابط ملف مباشر» بدل محاولة فشل غامضة.

### المرحلة 9 (الدفعة 2) — فحص الرابط + إصلاح الفيضان + كشف الـ panic (2026-12-17)
من اختبار المستخدم على الجهاز (صورتان):
1. **كشف الـ panic**: «فشل البدء: channel closed» كانت تعني أن مهمة
   `start_download` انفجرت (panic) لكن `run_on_runtime_async` كانت تبلع
   السبب. **الإصلاح**: استُبدل الـ oneshot بـ `JoinHandle` والتقاط
   `is_panic()` + استخراج رسالة الـ panic ⇒ أي انفجار مستقبلي يظهر
   بسببه الحقيقي بدل «channel closed».
   - **المرشّح الأقوى للسبب**: HTTP/3 (quinn) مفعّل، و`probe` يجرّبه
     **أولًا** لكل رابط https — لكن كل الاختبارات على خادم محلي HTTP،
     فمسار HTTP/3 **لم يُختبر على أندرويد قط**. (تعذّر إعادة الإنتاج
     محليًا: shell المضيف بلا شبكة مباشرة.) سيكشفه الـ panic الجديد.
2. **فيضان الورقة** «BOTTOM OVERFLOWED BY 21 PIXELS»: جسم ورقة الإضافة
   صار `SingleChildScrollView` داخل `ConstrainedBox` (بحدّ أقصى = ارتفاع
   الشاشة − لوحة المفاتيح) ⇒ لا فيضان مع الكيبورد المفتوح.
3. **فحص الرابط حيًا (طلب المستخدم)**: عند فقدان حقل الرابط للتركيز
   (`bridgeProbe`) تُعرض معلومات الرابط في بطاقة زجاجية: **البروتوكول
   (HTTP/1.1-2-3/FTP) + الحجم + دعم الاستكمال + نوع المحتوى** — فيشعر
   المستخدم أن التطبيق «قرا الرابط» قبل البدء. `controller.probeUrl()`.
4. حُقنت الأخطاء الحقيقية في كل المسارات (`describeError`).

**التحقق**: `flutter analyze lib` → **0 مشاكل**. `cargo build -p
odm-bridge --release` ناجح (35s). **APK جديد بُني** (`app-debug.apk` =
96.8 MB، 22:03) — بانتظار اختبار الجهاز (كشف الـ panic + فحص الرابط).

### المرحلة 9 (الدفعة 3) — 🎯 الإصلاح الجذري لـ panic الـ HTTPS (2026-12-17)
**أُعيد إنتاج الـ panic على الجهاز محليًا** (الشبكة تعمل في الـ shell؛
أُنشئ `crates/odm-engine/examples/probe_https.rs` يشغّل probe + تحميل كامل):
```
PANIC: Expect rustls-platform-verifier to be initialized
```
**السبب الجذري (مركّب من خطأين):**
1. `reqwest 0.13` مع rustls يستخدم `rustls-platform-verifier` الذي يتصل
   بـ JVM (`TrustManager`) على أندرويد — بدون تهيئة يـ panic عند أول طلب HTTPS.
2. `build_http3_client` كان يُبنى **خارج tokio runtime** فيفشل بـ
   `no async runtime found` → الـ fallback كان `reqwest::Client::new()`
   (عميل افتراضي يستخدم platform verifier) → الـ panic يحدث في
   **خطوة h3 الأولى** في كل رابط https (وليس في quinn كما كان متوقعًا).

**الإصلاح:**
- وحدة جديدة `crates/odm-engine/src/tls.rs`: تجميع جذور الثقة من:
  1. نظام أندرويد (`/apex/com.android.conscrypt/cacerts` + `/system/etc/security/cacerts`)
     — يحترم شهادات المستخدم/المؤسسة،
  2. `rustls-native-certs` لسطح المكتب،
  3. احتياطي مدمج `webpki-root-certs` (جذور Mozilla).
  كل جذر يُفحص عبر `rustls::RootCertStore` أولًا (ملف تالف واحد كان
  يُفشل بناء العميل كله)، ثم `ClientBuilder::tls_certs_only(roots)`.
  التحقق من الشهادات يبقى مفعّلًا بالكامل — فقط مصدر الجذور تغيّر.
- `http3_client` أصبح `tokio::sync::OnceCell` يُبنى **كسولًا داخل probe**
  (حيث يوجد runtime). لا رجوع أبدًا لـ `Client::new()` عند فشل البناء.
- إضافة تبعيات: `webpki-root-certs`, `rustls-native-certs`, `rustls` (كلها
  في الـ lock/cache — بلا إنترنت).

**التحقق على الجهاز (نفس بيئة التطبيق):**
```
probe https://proof.ovh.net/files/10Mb.dat → OK size=10485760 ranges=true http3=true
start_download (4 اتصالات، https) → COMPLETED: file=10485760 bytes -> PASS
cargo test -p odm-engine → 34 + 5 اختبارات ناجحة
```
`probe_https.rs` يبقى كأداة اختبار دخان (smoke) تعمل على الجهاز مباشرة.
**APK جديد بُني**: `app-debug.apk` = 106.3 MB (00:33، 18 ديسمبر) — جاهز
للتثبيت والاختبار على الجهاز (لا تغييرات Dart في هذه الدفعة؛ فقط المحرك).

### المرحلة 9 (الدفعة 4) — ملاحظات اختبار حقيقي: الفحص التلقائي + الرابط + النُسخ (2026-12-18)
من اختبار المستخدم على الجهاز (نجح التحميل فعليًا: 36.5MB @ 1.4MB/s بـ 8
اتصالات):
1. **الفحص لم يظهر قبل البدء**: كان يعمل فقط عند فقدان حقل الرابط للتركيز،
   والضغط على «نزّل الآن» يُغلق الورقة فورًا. **الإصلاح**:
   - فحص **تلقائي بعد 600ms** من آخر كتابة/لصق (`onChanged` + debounce)،
   - زر 🔍 «فحص الرابط» داخل الحقل للفحص الفوري،
   - مؤشر تحميل أثناء الفحص، ورقم تسلسلي يتجاهل النتائج القديمة.
2. **«فشل البدء: invalid URL: relative URL without a base»** عند إعادة لصق
   الرابط: السبب محتملًا محارف غير مرئية (RTL/zero-width) أو اختفاء
   `https://`. **الإصلاح**:
   - `utils/url.dart`: `normalizeUrlInput` (إزالة المسافات/المحارف
     الخفية، إصلاح `https:/`، إضافة `https://` تلقائيًا) +
     `isUsableDownloadUrl`،
   - نفس التنقية في الجسر `parse_user_url` (`api.rs`) مع 5 اختبارات وحدة،
   - رسالة عربية واضحة للرابط غير الصالح.
3. **علامة «نسخة» عند تكرار الاسم**:
   - المحرك يحجز الاسم الفريد **من البداية** (`reserve_destination` في
     `start_download`): لا تصادم `.part` بين تحميلين بنفس الاسم، ويظهر
     `file (1).ext` فورًا في البطاقة.
   - بطاقة التحميل: تعرض الاسم الأصلي + شارة كهرمانية `نسخة N` مع أيقونة
     نسخ (`_DuplicateBadge`)، بدل الاسم `file (1).ext` المبهم.
   - احتفظ بـ `unique_destination` عند الاكتمال كشبكة أمان (فحص الملف
     النهائي فقط — لا `.part` — لأن `.part` نفسه موجود لحظة الاكتمال).
   - ملف `.part` قديم بلا جلسة حيّة يُستكمل كما هو (اختبار الاستكمال).

**التحقق**: `flutter analyze lib` → **0 مشاكل**، `cargo test -p odm-engine -p
odm-bridge` → 34 + 10 اختبارات ناجحة (منها 5 لتنقية الرابط)، clippy نظيف.
**APK جديد**: `app-debug.apk` = 106.3 MB (01:00، 18 ديسمبر).

### المرحلة 9 (الدفعة 5) — مجلد التنزيلات العام + تغييره من الإعدادات (2026-12-18)
طلب المستخدم: التحميلات افتراضيًا في **مجلد باسم التطبيق داخل Downloads**
(مرئي في مدير الملفات/التطبيقات) والإمكانية لتغييره.

- **المجلد الافتراضي**: `Download/ODM` — عام ومرئي. Android 16 (SDK 36)
  يفرض scoped storage، فالكتابة المباشرة بمسار حقيقي تحتاج
  `MANAGE_EXTERNAL_STORAGE` («الوصول لكل الملفات»).
  - بدونه التطبيق **لا يتعطل**: التحميلات تنزل في `مجلد التطبيق/ODM`
    (app external files) ويظهر شريط تنبيه أعلى القائمة
    «التحميلات محفوظة داخل مجلد التطبيق — فعّل الوصول للملفات» يفتح الورقة.
  - زر «تفعيل الوصول» يفتح شاشة النظام `ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION`;
    عند العودة (`onResume` → قناة `storageAccessChanged`) تتحدث الحالة
    تلقائيًا ويتحول المجلد إلى `Download/ODM`.
- **قائمة `odm.app/storage` الأصيلة الجديدة** (`MainActivity.kt`):
  `getStorageInfo` (downloadDir/defaultDir/fallbackDir/hasAccess/usingFallback/isCustom)،
  `hasStorageAccess`، `requestStorageAccess`، `pickFolder` (SAF
  `ACTION_OPEN_DOCUMENT_TREE` + تحويل tree URI → مسار حقيقي لـ primary/SD)،
  `setDownloadDir` (حفظ في SharedPreferences + إنشاء المجلد)، `resetDownloadDir`.
- **Dart**:
  - `data/odm_storage.dart` أُعيد كتابته: `OdmStorageInfo` + `ValueNotifier`
    `OdmStorage.info` + `refresh()` (بمشاركة الطلب الجاري) + `setFolder`/
    `resetFolder`/`pickFolder`/`requestStorageAccess` + دعم سطح المكتب
    (`~/Downloads/ODM` مع حفظ المسار في `~/.odm/download_dir` وحوار مسار).
  - `shortenPath` للعرض: `Download/ODM` بدل `/storage/emulated/0/Download/ODM`،
    و`مجلد التطبيق/ODM` للاحتياطي.
  - `DownloadsController.start` يقرأ المجلد الحالي من `OdmStorage` (لا كاش قديم).
- **UI**:
  - ورقة جديدة `screens/download_location_sheet.dart`: مكان الحالي + شارة
    (افتراضي/مخصص/مؤقت)، بطاقة تحذير للإذن مع زر التفعيل، خيار «الافتراضي»
    و«اختيار مجلد آخر…» (SAF على أندرويد / حوار مسار على سطح المكتب)،
    ملاحظة أن التغيير يسري على التحميلات الجديدة.
  - زر مجلد 📁 في رأس الشاشة الرئيسية + `DownloadLocationPill` داخل ورقة
    الإضافة (يعرض «الحفظ في: …» + «تغيير»).
  - شريط `_StorageBanner` حين نكون على المجلد المؤقت.
- **AndroidManifest**: `android:label="ODM"` (بدل `odm_app`) + أذونات
  `MANAGE_EXTERNAL_STORAGE`، `WRITE_EXTERNAL_STORAGE` (maxSdk 29)،
  `READ_EXTERNAL_STORAGE` (maxSdk 32).
- ملاحظة توزيع: «الوصول لكل الملفات» مقبول لتطبيق تحميل/مدير ملفات لكنه
  يحتاج مراجعة لو رُفع على Google Play لاحقًا (بديل: MediaStore/SAF copy عند
  الاكتمال — مؤجل).

**التحقق**: `flutter analyze lib` → 0 مشاكل. Kotlin compile نجح بعد إصلاح
أسبقية `to` مع `&&` في `storageInfo()`.
**APK جديد**: `app-debug.apk` = 106.3 MB (01:54، 18 ديسمبر).


### المرحلة 9 (الدفعة 6) — إصلاح الاستكمال/التلف + تحديث الرابط + إعادة المحاولة وسط البث (2026-12-18)
طلب المستخدم: بعد الإيقاف المؤقت ثم الاستكمال «الملف باظ»، تحميل إصدار
GitHub فشل في المنتصف بـ `network error: error decoding response body`،
ولا توجد ميزة **تحديث الرابط** لاستكمال ملف برابط جديد.

**الأسباب الجذرية المُكتشفة والمُصلحة:**
1. **خطأ منتصف البث في وضع عدة اتصالات كان قاتلًا**: `stream_segment`
   كان يمرّر خطأ `response.chunk()` (مثل انقطاع الاتصال أو
   `error decoding response body`) عبر `?` بدون إعادة محاولة، فأي انقطاع
   لحظي يوقف التحميل كله. الآن任何一个 خطأ بث يُعاد منه **من آخر بايت
   مكتوب** مع إعادة عدّاد المحاولات عند إحراز تقدم (في المسارين الفردي
   والمتعدد).
2. **الإيقاف المؤقت كان يترك المهام/الاتصالات القديمة حيّة**، والاستئناف
   لم يكن يعيد تشغيل المهمة أصلًا إن انتهت (فشل/إلغاء). الآن:
   - `pause_download`: يوقف مهمة النقل فعليًا (إغلاق الاتصالات) ثم يحفظ
     المواضع الدقيقة في `.part.state` (بعد توقف الكتابة) ويضع الحالة
     Paused.
   - `resume_download`: يعيد تشغيل مهمة جديدة من `.part` + الـ sidecar
     للمتوقف/الفاشل/الملغي (مع حماية `RunGuard` + `task: JoinHandle`).
   - `cancel_download`: يوقف المهمة ثم يحفظ التقدم.
   - فكّ ارتباط `abort` (إيقاف الأشقاء عند فشل عامل) عن `is_cancelled`
     (إلغاء المستخدم) حتى لا يتحول فشل عامل إلى إلغاء وهمي.
3. **تلف الملف عند الاستكمال بمسار اتصال واحد**: `.part` المحجوز مسبقًا
   بحجم الملف كاملًا (من محاولة متعددة الاتصالات) كان يُعتبر «مكتملًا»
   لأن طوله = الحجم الكلي، فيُعاد تسميته ملفًا نهائيًا مليئًا بالأصفار!
   الآن `prepare_single` يستأنف فقط من `.part` **أقصر** من الحجم الكلي،
   وإلا يبدأ من الصفر. كما أن `.part.state` يحمل `download_id` لمنع خلط
   بيانات ملف قديم بنفس الاسم مع تحميل آخر.
4. **ميزة «تحديث الرابط»** (مطلوبة): رابط جديد لنفس التحميل يكمل من نفس
   النقطة:
   - محرك: `Engine::update_download_url(id, new_url)` يفحص الرابط الجديد،
     يرفض خلط ملف بحجم مختلف إن وُجد تقدم، يعيد البدء من الصفر فقط إذا لم
     يدعم الرابط الجديد Range أو لم يوجد تقدم، يحدّث `url/final_url/probe`،
     ثم يستأنف تلقائيًا (ويوقف/يعيد تشغيل الاتصالات النشطة بالرابط الجديد).
     `http_segment` يقرأ الرابط في كل محاولة.
   - جسر + Dart: `bridge_update_download_url` (codegen 2.13.0 أُعيد توليده)
     و`DownloadsController.updateUrl`.
   - واجهة: زر 🔗 على بطاقة التحميل (غير المكتمل) يفتح حوار «تحديث الرابط»
     مع تحقق `normalizeUrlInput` ورسائل نجاح/خطأ عربية، وزر ▶ للاستكمال
     أصبح يظهر أيضًا للتحميلات **الفاشلة** والملغاة.

**الاختبارات الجديدة (6)** في `crates/odm-engine/tests/http_download.rs`:
إعادة المحاولة بعد قطع منتصف الجسم (`truncate_first` يحاكي
`error decoding response body`)، إيقاف/استكمال متعدد وفردي مع تحقق
بايت-بايت، عدم اعتبار `.part` المحجوز مكتملًا، استكمال تحميل فاشل بعد
شفاء الخادم، وتحديث الرابط من paused مع إثبات أن الطلبات بدأت من
منتصف الملف (Range > 0).
**تحقق حقيقي على الجهاز**: `repro_gh.rs` نزّل إصدار GitHub (48.1 MB) عبر
HTTP/3 مع إيقاف مؤقت عند 9 MB ثم استكمال — sha256 مطابق
`4be53534…fd06b52`. `cargo test --workspace` = **94 ناجحًا، 0 فشل**.
`flutter analyze lib` = **No issues found**.

### المرحلة 9 (الدفعة 7) — إصلاح الشاشة الحمراء لحوار تحديث الرابط + الإزالة/الحذف (2026-12-18)
- **الشاشة الحمراء**: `framework.dart:6286 _dependents.isEmpty` كانت نتيجة
  ثانوية لخطأ `A TextEditingController was used after being disposed`:
  حوار «تحديث الرابط» كان يعمل `controller.dispose()` فور رجوع
  `showDialog` (قبل انتهاء أنيميشن الخروج وتفكيك الـ TextField).
  الحل: `_UpdateUrlDialog` أصبح StatefulWidget يملك الـ controller ويُحرّره
  في `State.dispose` بعد التفكيك الفعلي، مع `scrollable: true`.
  أُصلح نفس النمط في حوار مسار المجلد بسطح المكتب (`TextFormField` بدون
  controller خارجي).
- **زر ✕ الأحمر**: كان «إلغاء» فقط (يوقف التحميل ويترك `.part`).
  الآن يفتح حوار **«إزالة التحميل»** بثلاثة اختيارات صريحة:
  «إلغاء» / «إزالة من القائمة» (يبقي الملف) / «حذف الملف» (يحذف من
  التخزين — الجزئي لغير المكتمل أو الملف النهائي للمكتمل).
  أُضيف زر ✕ أيضًا للبطاقات المكتملة (بجانب ✓) لإزالتها/حذف ملفها.
  - محرك: `Engine::remove_download(id, delete_files)` يوقف المهمة
    (`stop_task`)، يحفظ/ينظف الحالة، يحذف الملف المملوك عند الطلب،
    يزيل من السجل في الذاكرة ومن جدول `downloads` في SQLite.
  - جسر + Dart: `bridge_remove_download` (codegen أُعيد توليده) و
    `DownloadsController.remove(id, deleteFiles:)`.
- **اختبارات**: اختبارا Widget في `mobile/flutter_app/test/dialog_lifecycle_test.dart`
  (فتح/إلغاء/رابط غير صالح/تأكيد حوار تحديث الرابط + حوار الإزالة
  باختياريه) — يمنعان رجوع الشاشة الحمراء. واختبارا محرك لحذف ملف
  تحميل نشط (`.part` + `.state`) وحذف ملف مكتمل.
  المجموع: **96 اختبار Rust + اختبارا Flutter Widget** ناجحة،
  `flutter analyze lib` = No issues.

### المرحلة 9 (الدفعة 8) — تنظيف ملفات `.part.state` اليتيمة (سبب بقائها بعد الإزالة) (2026-12-18)
- **السبب الجذري**: مهمة «مراسل التقدم» (`spawn_progress_reporter`) كانت
  تُنشأ بـ `tokio::spawn` كهاندل محلي؛ `JoinHandle::drop` لا يُلغي المهمة.
  عند الإيقاف/الإلغاء/الإزالة كان `stop_task` يلغي مهمة النقل فقط، فيبقى
  المراسل حيًّا للأبد يكتب `.part.state` كل ثانية ويحدّث قاعدة البيانات
  ويبث أحداث Progress (وكانت تتراكم نسخ منه بعد كل استئناف). لذلك كانت
  الملفات تُعاد كتابتها بعد حذفها.
- **الإصلاح**:
  - `DownloadSession.reporter` يملك الهاندل؛ `spawn_progress_reporter`
    أصبحت `async` توقف أي مراسل سابق أولًا، وحلقتها تخرج إذا
    `!running || should_stop`.
  - `RunGuard::drop` يستدعي `abort_reporter()` (يُغطي الخروج الطبيعي/
    الذعر/`abort`)، و`stop_task` ينتظر `stop_reporter().await`،
    ودوال النقل (HTTP فردي/متعدد، FTP) تنتظر `stop_reporter().await`
    بدل `abort()` فقط.
  - `remove_resume_state` يحذف `.part.state.tmp` أيضًا؛
    `remove_download(delete_files=true)` لم يعد يكتب حالة قبل الحذف،
    و«الإزالة من القائمة فقط» تحفظ الحالة بعد توقف المراسل.
  - **تنظيف تلقائي عند بدء التطبيق**: `cleanup_orphan_states(dir)` (Rust)
    + `bridge_cleanup_orphan_states` + استدعاؤها من `DownloadsController.init`
    على مجلد التحميل الحالي والافتراضي — تحذف أي `.part.state`/`.tmp`
    بلا `.part` مقابل (بقايا النسخ القديمة تختفي أول تشغيل).
- **اختبارات جديدة**: `pause_stops_progress_reporter` (لا أحداث Progress
  بعد الإيقاف)، `remove_from_list_only_keeps_partial_files_and_state_stable`،
  تقوية اختباري الإزالة بالانتظار 1.6 ثانية والتأكد من خلو المجلد تمامًا،
  و`cleanup_orphan_states_removes_only_sidecars_without_part`.

### المرحلة 9 (الدفعة 9) — بحث + فلاتر الحالة + فتح الملف + إعادة التسمية (2026-12-18)
- **المحرك**: `Engine::rename_download(id, new_name)`:
  يرفض التحميل النشط، يتحقق من الاسم (لا فراغ/`..`/فواصل مسار/طول > 255)،
  يرفض الاستبدال إن وُجد ملف/جزئي بنفس الاسم، ويعيد تسمية الملف النهائي
  للمكتمل أو `.part` + `.part.state` (+ `.tmp`) لغير المكتمل ثم يحدّث
  السجل و SQLite — فيستأنف التحميل الموقوف بعد التسمية بنجاح.
- **الجسر + Dart**: `bridge_rename_download` و`DownloadsController.rename`.
- **أندرويد**: قناة `odm.app/files` → `openFile` عبر `FileProvider`
  (`content://` + `ACTION_VIEW` chooser، لأن `file://` ممنوع من أندرويد 7)،
  مع مزوّد في `AndroidManifest.xml` و`res/xml/file_paths.xml` يغطي
  التخزين العام والمجلد الخاص بالتطبيق. سطح المكتب: `xdg-open`/`open`/`start`
  عبر `OdmFileOpener`.
- **الواجهة**:
  - بحث فوري بالاسم أو الرابط + شرائح فلترة بعدّادات حية
    (الكل/نشط/مكتمل/متوقف/فشل/ملغى) + حالة «مفيش نتائج مطابقة» بزر
    «مسح البحث والفلترة».
  - بطاقة المكتمل: زر **فتح الملف** + **إعادة التسمية** (حوار
    `_RenameDialog` يملك الـ controller ويُفرّغه في `dispose` + تحقق
    ورسائل عربية) + **إزالة التحميل**.
- **اختبارات**: `rename_completed_download_moves_file_and_validates_name`،
  `rename_paused_download_moves_part_and_sidecar_then_resumes` (Rust)،
  واختبارات Widget: حوار إعادة التسمية + البحث/الفلترة + أزرار بطاقة
  المكتمل (`test/downloads_screen_test.dart`, `test/dialog_lifecycle_test.dart`).

### المرحلة 9 (الدفعة 10) — إصلاحات ملاحظات APK 03:31: الفلاتر + البحث + ترتيب البطاقة + تثبيت APK (2026-12-18)
- **الفلاتر والعدّادات**: «نشط» = `downloading/retrying/checking` فقط،
  وشريط الإحصاء العلوي بقى يستخدم نفس التعريف (كان يعدّ المتوقف مؤقتًا
  نشطًا ويعرض سرعته القديمة فيظهر «1 نشط» فوق شريحة «نشط · 0»). كما
  تُمسح السرعات/العينات للعناصر غير النشطة فورًا عند الإيقاف المؤقت.
  شرائح الفلترة بقت `Wrap` بدل التمرير الأفقي — كل الشرائح والعدّادات
  ظاهرة على شاشة 360dp من غير قطع («فش…» اختفت).
- **البحث المتسامح** (`lib/utils/search.dart`): غير حساس لحالة الأحرف،
  ويقسّم الاستعلام على المسافات ويشترط وجود كل كلمة في اسم الملف/الرابط
  (فـ `mister do` و`MISTER   DO` و`misterdo` تجد
  `MisterDownloadManager-0.6.0-…apk`)، ويتجاهل التشكيل/التطويل ويوحّد
  أشكال الأحرف العربية (أ/أ/إ/آ، ة/ه، ى/ي). البحث يشمل الاسم مع/بدون
  لاحقة النسخة ` (1)` والرابطين.
- **بطاقة التحميل**: الأزرار (فتح/تسمية/إزالة أو رابط/إيقاف/إزالة) انتقلت
  لصف مستقل أسفل شريط التقدم، فيأخذ اسم الملف كامل عرض البطاقة تقريبًا
  (بدل `MisterDownl…`) مع مسافات موحّدة بين الأزرار.
- **تثبيت APK من «فتح الملف»**:
  - `REQUEST_INSTALL_PACKAGES` في `AndroidManifest.xml`.
  - في `MainActivity`: لو مش مسموح «تثبيت تطبيقات غير معروفة» يفتح
    `ACTION_MANAGE_UNKNOWN_APP_SOURCES` لـ ODM ويحفظ مسار الـ APK، وأول
    ما يرجع (`onResume`) بعد التفعيل يكمل ويطلق مثبّت الحزمة مباشرة عبر
    `FileProvider` + `application/vnd.android.package-archive` (بدون
    chooser). لو الإذن مرفوض يظهر SnackBar واضح بالعربي.
- **اختبارات جديدة**: `test/search_test.dart` (حالة الأحرف/المسافات/
  التشكيل/العربية/لاحقة النسخة)، واختبار Widget للبحث والفلاتر على شاشة
  360dp + اختبار تخطيط 360dp (عدم قص الشرائح واتساع عنوان الملف). إجمالي
  اختبارات Flutter: 10 ناجحة.

### المرحلة 9 (الدفعة 11) — الأداء + APK release + ترتيب الملفات في مجلدات + توضيح «بيتحمّل/موقوف» (2026-12-18)
- **سبب اللاج**: بناء debug (JIT + تأكيدات) + خلفية الشفق كانت تُعاد رسمها
  بـ 60 إطارًا/ثانية (3 تدرجات شعاعية بعرض الشاشة كل إطار). الحل:
  - خلفية الشفق بقت `ValueNotifier` + مؤقّت ~8 إطار/ثانية فقط داخل
    `RepaintBoundary` (الحركة بطيئة أصلًا فمفيش فرق مرئي) — تكلفة أقل ~7×.
  - `scripts/build-apk.sh` بقى يبني **release** افتراضيًا (`sh scripts/build-apk.sh`
    → `app-release.apk`) مع إمكانية `debug` كوسيط.
- **بناء release**: نجح عبر qemu (`app-release.apk` 26.9 MB بدل 106 MB) بعد
  ربط `/system` و`/vendor` و`/apex` داخل proot حتى يعمل `qemu-x86_64` الخاص
  بـ Flutter AOT؛ `scripts/build-apk.sh` بقى يبني release افتراضيًا.
- **توضيح الفلاتر**: «نشط» بقت «بيتحمّل» و«متوقف» بقت «موقوف»، وشريط
  الإحصاء بيقول «N بيتحمّل» — فمفيش لبس لما التحميل يتوقف مؤقتًا: بينتقل
  من «بيتحمّل» لـ«موقوف» والعدّادين متسقين.
- **ترتيب تلقائي في مجلدات** (`lib/utils/organize.dart` + `DownloadsController.start`):
  - اكتشاف التصنيف من الامتداد لو المستخدم سابه «عام» (apk→Programs،
    mp4/mkv→Video، mp3/flac→Audio، zip→Archives، pdf→Documents، صور→Images،
    غيرها→Other).
  - الوجهة بقت `<المجلد المختار>/<المجلد النوعي>/<الاسم>` — الأساس لسه
    Download/ODM أو اللي المستخدم اختاره من منتقي المجلدات.
  - مفتاح «ترتيب تلقائي في مجلدات» في شيت إضافة التحميل (مفعّل افتراضيًا).
  - كشف النسخ المكرّرة (`file (1).ext` + شارة «نسخة N») كان موجودًا ومستمر.
- **تفاصيل صغيرة**: اسم الملف في البطاقة بقى LTR (القص من الآخر صح)،
  ومقاس `المُنزَّل / الكلي` معزول باتجاه LTR فالأرقام مش بتتقلب حول الشرطة.
- **اختبارات**: `test/organize_test.dart` (اكتشاف الأنواع والمجلدات) —
  إجمالي Flutter 12 اختبارًا ناجحًا، وanalyze نظيف.

### المرحلة 9 (الدفعة 12) — فتح المجلد + شاشة الطوابير + إصلاح مجدوِل الطوابير (2026-12-18)
- **فتح المجلد**:
  - زر «فتح المجلد» (أيقونة فولدر) في كل بطاقة تحميل — سواء المكتمل أو
    الجاري/الموقوف — يفتح المجلد الأب للملف في مدير الملفات.
  - أندرويد: قناة `odm.app/files` → `openFolder` تفتح مجلد النظام عبر
    `ExternalStorageProvider` (`content://com.android.externalstorage.documents/
    document/primary%3A...` بنوع `vnd.android.document/directory`)، بدون
    `file://`. سطح المكتب: `xdg-open` / `open` / `explorer`.
- **شاشة الطوابير** (`lib/screens/queues_screen.dart`, `lib/utils/queue_format.dart`):
  - زر جديد في الهيدر (أيقونة قائمة التشغيل) → شاشة الطوابير.
  - قائمة بطاقات لكل طابور: الاسم، الجدولة (فوري / يوميًا HH:MM / مرة
    واحدة بتاريخ ووقت)، أقصى تزامن، «مع بدء التطبيق»، إجراء الانتهاء،
    عناصر الطابور بحالتها وزر شيل من الطابور.
  - أزرار «ابدأ» و«إيقاف/استئناف» (تستدعي `bridge_queue_start/stop`) و«إضافة
    تحميل» (تختار من التحميلات غير المكتملة) و«حذف الطابور» بتأكيد.
  - شيت «طابور جديد»: الاسم، الجدولة (فوري/يوميًا مع منتقي وقت/مرة واحدة
    مع منتقي تاريخ ووقت)، أقصى عدد تحميلات معًا (1/2/3/4/6/8)، إجراء
    الانتهاء (لا شيء/إغلاق التطبيق/نوم/سبات/إيقاف الجهاز)، ومفتاح
    «تشغيل تلقائي مع بدء التطبيق». تنبيه أن إيقاف/نوم/سبات الجهاز لسطح
    المكتب و«إغلاق التطبيق» لأندرويد.
  - تحديث تلقائي كل 1.8 ثانية، وتحديث قائمة التحميلات بعد التشغيل/الإيقاف.
  - هيدر الشاشة الرئيسية اتضغط (أزرار 40px) عشان يستوعب زر الطوابير مع
    «مكان الحفظ» والثيم من غير قص على 360dp.
- **إصلاحات المحرك في `QueueScheduler`** (`crates/odm-engine/src/queue.rs`):
  - `start_queue` بقت تعدّ العناصر النشطة من حالة كل عنصر في الطابور (مش كل
    تحميلات المحرك)، وتفلتر المكتمل قبل ما تاخد عدد الـ slots — قبل كده
    العناصر المكتملة في الأول كانت بتاكل الـ slots فالعناصر اللي بعدها
    متبدأش.
  - العناصر الموقوفة/الفاشلة/الملغية/المنتظرة بتستأنف نفس سجل التحميل عبر
    `resume_download` (بدل `start_download` اللي كان بيعمل سجل جديد).
  - منع تكرار التشغيل التلقائي كل ثانية: مفتاح إطلاق (`startup` /
    `daily-YYYYMMDDHHMM` / `once`) ومتابعة آخر مفتاح لكل طابور، فالإيقاف
    اليدوي مش بيترجع تلقائيًا كل tick، والجدولة اليومية تشتغل مرة واحدة في
    دقيقتها، والمرة الواحدة مرة واحدة.
  - إجراء الانتهاء يتنفّذ مرة واحدة لكل اكتمال (ويتصفّر لو اتضاف شغل جديد).
- **اختبارات جديدة**:
  - Rust: 4 اختبارات في `queue::tests` (فوري/يومي/مرة واحدة/بدء مع
    التطبيق) → إجمالي 105 اختبارات ناجحة، clippy نظيف.
  - Flutter: `test/queue_format_test.dart` + `test/queues_screen_test.dart`
    (قائمة الطوابير، ابدأ/إيقاف، إضافة/شيل عنصر، إنشاء طابور، حذف بتأكيد)
    → إجمالي 14 اختبارًا ناجحًا، analyze نظيف.

### المرحلة 9 (الدفعة 13) — السجل + التوصيات الذكية (2026-12-18)
- **المحرك**:
  - `DownloadSession.started_at` + `record_history()` عند اكتمال كل تحميل:
    سجل جديد في جدول `download_history` (المضيف/الامتداد/الحجم/المدة/
    متوسط السرعة) — أفضل جهد، فشل السجل لا يفشل التحميل.
  - `Engine::history(limit)` و`Engine::recommendations()`: توصيات محلية
    بدون نت — مضيف اتحمّل منه مرتين فأكثر (ثقة 50%+10% لكل زيادة) ونوع
    ملف اتحمّل 3 مرات فأكثر، مرتبة بالثقة.
- **الجسر**: `bridge_history_json(limit)` و`bridge_recommendations_json()`
  بترجع JSON (بدل DTOs جديدة) + إعادة توليد bindings.
- **الواجهة**:
  - شاشة «السجل» (`lib/screens/history_screen.dart`) من زر جديد في الهيدر:
    تبويبان «السجل · N» و«التوصيات · N»، بطاقات زجاجية للمضيف والتاريخ
    والحجم والمدة ومتوسط السرعة، وتوصيات بشارة ثقة وزر
    «ابدأ تحميل من هنا».
  - `AddDownloadSheet.show(..., initialUrl:)` يملأ الرابط ويفحصه فورًا
    لما تفتح التوصية شيت الإضافة.
  - `lib/data/history_api.dart` Models + JSON decoding + seam قابل
    للاختبار بـ fake.
  - أزرار الهيدر بقت 38px بمسافات 4px عشان 4 أزرار (طوابير/مكان الحفظ/
    سجل/ثيم) ما تقصش العنوان على 360dp.
- **اختبارات**: Rust `completed_downloads_record_history_and_recommendations`
  → 106 اختبارًا ناجحًا، وFlutter 3 اختبارات شاشة السجل → 17 اختبارًا
  ناجحًا، وanalyze نظيف.

### المرحلة 9 (الدفعة 14) — شاشة الإعدادات: 12 صفحة حقيقية فوق إعدادات المحرك (2026-12-18)
- **المحرك**: `AppConfig` كبر بمفاتيح جديدة (`#[serde(default)]` على الهيكل
  كله + حقول بمفاتيح غائبة آمنة لأي ملف قديم): الترتيب التلقائي، تأكيد
  الحذف، التقاط الحافظة، تقارير الأعطال، بدء مع النظام، أصوات الإشعارات،
  فك الأرشيف، البروكسي (`proxy_url`)، والمواقع المستثناة.
- **تطبيق حيّ**: `Engine.config` بقى `RwLock<AppConfig>` مع
  `config_snapshot()` و`update_config()` (تحقق + حفظ + تبديل)، و`set_config_path`
  لمسار صريح (أندرويد: مجلد التطبيق الخاص). تغيير البروكسي/HTTP2/HTTP3
  يعيد بناء عميل HTTP (القديم يكمّل الجاري)؛ البروكسي عبر `reqwest::Proxy::all`
  ويدعم http/https/socks4/socks5 مع بيانات اعتماد.
- **الجسر**: `bridge_config_json()` و`bridge_update_config(patch_json)` (JSON
  patch جزئي فوق الحالي) + `bridge_init(config_path)` — أُعيد توليد الربط.
- **الواجهة**: `AppSettings` (singleton + seam للاختبار) و`lib/screens/settings_screen.dart`
  بـ 12 صفحة: عام (ثيم/لغة/تأكيد حذف/حافظة/أعطال/بدء مع النظام) · أنواع
  الملفات (مواقع مستثناة) · مكان الحفظ (المجلد الحالي + تغيير/استعادة +
  الترتيب التلقائي) · التنزيلات (اتصالات افتراضية 4/8/16/32 + حد سرعة
  كيلوبايت/ث) · الاتصال (HTTP/2 · HTTP/3) · التحكم عن بعد · بروكسي/SOCKS
  (نوع+عنوان `user:pass@host:port`) · حسابات المواقع · الديبريد · الأصوات ·
  الإقليمي (لغة) · الأرشيف. الصفحات القادمة (ريموت/حسابات/فك أرشيف) تقول
  صراحة إنها مرحلة لاحقة بدل ما تدّعي.
- **دمج فعلي**: الثيم واللغة في `app.dart` بيتبعوا الإعدادات (زر الشمس
  بيبدّل داكن/فاتح ويحفظ)، ترتيب المجلدات وحد السرعة والاتصالات الافتراضية
  بيقروا من الإعدادات في `DownloadsController.start`/شيت الإضافة، وأصوات
  الإكمال/الفشل شغالة عند التفعيل، و«تأكيد قبل الحذف» لو مقفول بيخلي
  الإزالة من القائمة فقط.
- **اختبارات**: Rust 109 ناجحًا (منها إعدادات قديمة تُقرأ + round-trip
  للمفاتيح الجديدة + `update_config` حفظ/تحقق/تبديل)، وFlutter 22 ناجحًا
  (منها 5 لشاشة الإعدادات)، وclippy نظيف، وanalyze نظيف. أُصلح أثناء
  العمل: ملخصات شاشة الإعدادات تُعاد بناؤها بعد الرجوع من أي صفحة.

### المرحلة 9 (الدفعة 15) — إصلاحات تجربة المستخدم: ترجمة إنجليزية فعلية + بروكسي آمن + التقاط الحافظة (2026-12-18)
- **اللغة الإنجليزية شغالة فعليًا** (كانت بتغيّر الاتجاه بس):
  - `lib/l10n/odm_strings.dart`: قاموس عربي/إنجليزي كامل (~180 مفتاحًا) +
    `LocalizationsDelegate` مسجّل في `app.dart` — تبديل اللغة في الإعدادات
    بيترجم كل الشاشات (الرئيسية/البطاقة/الإضافة/الإعدادات/الطوابير/السجل/
    مكان الحفظ) وبيقلب RTL/LTR معًا.
  - `utils/queue_format.dart` بياخد `OdmStrings` اختياريًا (افتراضي عربي،
    فالاختبارات القديمة زي ما هي).
- **البروكسي بقى آمن** (كان بيبوّظ الفحص والتحميل بصمت):
  - المحرك يتحقق من صيغة `proxy_url` في `validate_config` (http/https/
    socks4/socks5 + host إجباري).
  - عند وجود بروكسي يُعطّل HTTP/3 تلقائيًا (QUIC مبيعديش من البروكسي).
  - `Engine::test_proxy` + `bridge_test_proxy`: زر «اختبار الاتصال» في
    صفحة البروكسي، و«حفظ وتطبيق» بيختبر الأول و**يرفض حفظ** بروكسي لا
    يستجيب برسالة واضحة بدل ما يبوّظ كل فحص بعد كده.
  - اختبار تكامل ببروكسي HTTP محلي حقيقي: الفحص بيعدي منه وبيشوف الحجم.
- **التقاط الحافظة بقى حقيقي**: `DownloadsScreen` بيراقب دورة حياة
  التطبيق؛ عند الفتح/الرجوع للواجهة يفحص الحافظة (لو الإعداد مفعّل) ولو
  لقى رابط يعرض SnackBar «رابط منسوخ: …» بزر «نزّل الآن» يفتح شيت الإضافة
  مملوءًا — من غير تكرار لنفس الرابط.
- **اختبارات**: Rust 111 ناجحًا (منها تحقق البروكسي + بروكسي محلي فعلي)،
  وFlutter 24 ناجحًا (منها ترجمة إنجليزية + LTR، ورفض بروكسي ميت)،
  وclippy/analyze نضاف.

### المرحلة 9 (الدفعة 16) — ملاحظات المستخدم: بطاقة حافظة زجاجية + ألوان قابلة للاختيار + تنسيق أرقام مستقل + بروكسي أوضح (2026-12-18)
- **الحافظة بشكل التطبيق**: الـ SnackBar الأبيض الافتراضي استُبدل ببطاقة
  زجاجية (`_ClipboardBanner`: أيقونة رابط + العنوان + الرابط LTR مقصوص +
  «نزّل الآن» + إغلاق) تظهر تحت الهيدر وتختفي تلقائيًا بعد 12 ثانية.
- **ألوان التطبيق قابلة للاختيار**: 6 تدرّجات تمييز (أزرق/سماوي/بنفسجي/
  أخضر/برتقالي/وردي) في الإعدادات ← عام ← «لون التمييز». التنفيذ:
  `OdmColors.accentBlue/Violet/Cyan` بقت متغيرات تُضبط بـ `applyAccent(id)`
  (تُحفظ في `accent_color` ويطبقها `OdmApp` عند كل مزامنة إعدادات — الثيم
  والشفق والتدرّجات والشارات كلها تتبع اللون). كمان قُوّي تباين الوضع
  الفاتح (نصوص أدكن + تعتيم زجاج أعلى قليلًا) بعد ملاحظة إنه «باهت».
- **تنسيق الأرقام مستقل عن اللغة**: الإعداد `number_format`
  (`western` 0123 / `arabic` ٠١٢٣`) في صفحة الإقليمي، منفصل تمامًا عن
  اختيار لغة التطبيق. يُطبق عبر `localizeDigits` في `formatBytes`/
  `formatSpeed`/`formatDuration` وساعة الطوابير وتواريخ السجل وعدّادات
  الشرائح.
- **البروكسي أوضح**: رسالة الرفض بقت قصيرة بالعربي بسبب محدد (لا يوجد
  بروكسي على العنوان والمنفذ / انتهت المهلة / تعذّر إيجاد العنوان) بدل
  خطأ reqwest الإنجليزي الطويل الملخبط في RTL، مع ملحوظة صريحة إن
  `127.0.0.1` يعني البروكسي على نفس الهاتف (القيم في الصور كانت أمثلة
  الـ hint نفسها).
- **اختبارات**: Rust 112 ناجحًا، وFlutter 26 ناجحًا (منها اختيار اللون
  وتنسيق الأرقام)، وclippy/analyze نضاف.

### المرحلة 9 (الدفعة 17) — لون رصاصي داكن + وضوح نص الوضع الفاتح (2026-12-18)
- preset سابع `graphite` (رصاصي داكن: ‎#334155 → ‎#64748B) ضمن ألوان
  التمييز في الإعدادات ← عام، ومقبول في تحقق `accent_color` في المحرك.
- وضوح النص في الوضع الفاتح: لون نص التمييز بقى `OdmColors.accentText(isDark)`
  (الأساسي الغامق في الفاتح بدل السماوي المبهر) في ملخصات الإعدادات ومسار
  المجلد ورابط بطاقة الحافظة، مع تعميق خلفية الفاتح (`#E7EDF7`) وتغميق
  النص الثالثي — النص بقى يقرأ بوضوح من غير تدقيق/إبهار.

### المرحلة 9 (الدفعة 18) — وضوح القراءة في الوضع الفاتح: إلغاء بلور الشيتات + تعتيم الزجاج الفاتح (2026-12-18)
- سبب الصورة: شيت إضافة التحميل كان `blurSigma: 6` فبقع الشفق المبلرة
  ظهرت ورا النص، وأسطح الوضع الفاتح شفافة زيادة فبقت الملصقات (فحص الرابط)
  والمسار/«تغيير» باهتة.
- الإصلاح:
  - إلغاء البلور من كل الشيتات (إضافة تحميل / مكان الحفظ / الطوابير) —
    صفر كما هو الأصل في نظام الزجاج.
  - تعتيم أسطح الزجاج في الوضع الفاتح فقط (subtle ‎.68 / regular ‎.80 /
    strong ‎.90 بدل ‎.50/.62/.75) فالنص فوق خلفية هادئة؛ الداكن كما هو.
  - ملصقات فحص الرابط بقت `labelMedium` (ثانوي غامق) بدل `labelSmall`
    (ثالثي باهت)، وأيقوناتها بلون نص التمييز القابل للقراءة.
  - `DownloadLocationPill`: المسار بلون النص الأساسي، و«تغيير» وأيقونة
    المجلد بلون التمييز القابل للقراءة.
  - تغميق `lightTextTertiary` إلى ‎#3E4C63.

### المرحلة 9 (الدفعة 19) — أسطح الوضع الفاتح شبه صلبة: منع ظهور الشاشة الخلفية من خلال الشيتات (2026-12-18)
- صورة المستخدم أظهرت محتوى الشاشة الخلفية (بطاقة الحالة الفارغة) ظاهرًا
  من خلال شيت إضافة التحميل فبتخبط النصوص في بعضها.
- تعتيم الزجاج في الوضع الفاتح بقى: subtle ‎.85 / regular ‎.93 / strong
  ‎.98 (الداكن كما هو شفاف). الشيتات عمليًا صلبة في الفاتح فمفيش أي
  محتوى خلفي ظاهر منها، والنص فوق خلفية هادئة تمامًا.

### المرحلة 9 (الدفعة 20) — السبب الجذري للشفافية/الوضوح: BoxDecoration كان بيتجاهل لون الزجاج (2026-12-18)
- **السبب الحقيقي**: `OdmGlassSurface` كان يحط `color: style.fill` و
  `gradient: sheen` في نفس `BoxDecoration` — وFlutter بيتجاهل الـ`color`
  تمامًا لو فيه `gradient`. يعني كل تعتيمات 9.16–9.19 للفل الفاتح عمرها
  ما اتطبقت أصلًا، واللي كان ظاهر هو تدرّج أبيض شفاف بس → الشاشة الخلفية
  والنص باهتين/متخبطين في الوضع الفاتح.
- **الإصلاح**: الفل بقى `BoxDecoration(color: fill, border)` مستقل،
  والـ sheen طبقة `DecoratedBox` منفصلة فوقه جوه `Stack` (تحت المحتوى).
  كمان حدود الفاتح بقت خط رمادي مزرق خفيف بدل أبيض على أبيض، وأيقونات/
  عناوين التمييز في الشيتات والسجل والطوابير والبطاقات بقت بلون نص مقروء
  (`accentText`)، والـ hint والمقبض في الفاتح أغمق.
- **اختبارات**: ملف `test/odm_glass_test.dart` يتأكد إن مفيش BoxDecoration
  فيه color+gradient مع بعض، وإن الفل الفاتح شبه صلب (alpha > 0.9) والداكن
  شفاف (alpha < 0.15). 28 اختبار Flutter ناجح.

### المرحلة 10 (الدفعة 1) — مشاركة أندرويد: بديل «العلامة العائمة» على الهاتف (2026-12-18)
- **تسجيل ODM كهدف مشاركة**: `AndroidManifest.xml` فيه intent-filter لـ
  `ACTION_SEND` و`ACTION_SEND_MULTIPLE` (text/plain) — ODM بقى يظهر في
  قائمة «مشاركة» من أي متصفح يشغّل فيديو أو أي تطبيق يشارك نصًا/رابطًا.
- **MainActivity**: قناة `odm.app/share` — بتجمع النصوص المشاركة من
  `EXTRA_TEXT` (مع fallback لـ `ClipData`)، بتحتفظ بيها لو التطبيق بيتفتح
  لأول مرة (drain عند التشغيل) وبتبعت ping لـ Dart لو التطبيق مفتوح
  (`onNewIntent` → `onShareAvailable`).
- **Dart**: `ShareIntents` (`lib/data/share_intents.dart`) + استخراج
  الروابط من النص المتشابك (`extractUrlsFromText`: تنظيف علامات الترقيم،
  توحيد الـ scheme، حذف المكرر، دعم http/https/ftp/ftps) في `utils/url.dart`.
- **الواجهة**:
  - رابط واحد → شيت «تحميل جديد» الزجاجي معبّأ بالرابط وفحصه التلقائي.
  - روابط متعددة → `SharedLinksSheet`: قائمة زجاجية بالروابط (اسم الملف
    + الرابط + إزالة)، مكان الحفظ، presets 4/8/16/32، ترتيب تلقائي،
    وزر «نزّل الكل (N)» — يبدأ الكل دفعة واحدة مع إبقاء الفاشل مع سبب
    الفشل. الروابط الجديدة اللي توصل والشيت مفتوح بتتصفّ وتُعرض بالترتيب.
- **اختبارات**: `test/share_intents_test.dart` (استخراج الروابط، الشيت
  الجماعي، فتح شيت الإضافة للرابط الواحد، توجيه المشاركة المتعددة) —
  إجمالي 37 اختبار Flutter ناجح، وanalyze نظيف.

### المرحلة 10 (الدفعة 2) — خلفيات التطبيق (شفق/موجة/نجوم/صورتك) + إصلاح وضوح شيت الوضع الليلي (2026-12-18)
- **خلفيات قابلة للاختيار** (من `design/DESIGN_PROPOSAL.md` §2):
  - `AppConfig.wallpaper`: `aurora` (الافتراضي) | `waves` | `stars` | `image`،
    و`wallpaper_path` لمسار الصورة الشخصية؛ `validate_config` يرفض أي قيمة
    غير معروفة، واختبار Rust جديد `wallpaper_defaults_and_validation`.
  - `lib/theme/odm_wallpaper.dart` — `OdmWallpaper` (يستمع لـ `AppSettings`):
    - **شفق قطبي**: `OdmAurora` الحالي كما هو.
    - **موجة سائلة**: `_WallpaperPainter` — 3 نطاقات تدرج أزرق/بنفسجي/سماوي
      بتمايل بطيء (8 fps لتوفير الأداء على الهواتف المتوسطة).
    - **نجوم هادئة**: 90 نجمة ثابتة المواضع بتلألؤ خفيف.
    - **صورتك**: `Image.file` مع تعتيم متدرج خفيف فوق الصورة للقراءة،
      وفallback تلقائي للشفق لو الملف مش موجود.
  - كل الشاشات (الرئيسية/الطوابير/السجل/الإعدادات) بقت بتستخدم `OdmWallpaper`.
  - **الإعدادات → عام → «خلفية التطبيق»**: 4 مربعات معاينة (المعاينة
    الحقيقية لكل خلفية + علامة ✓ للمختارة)، واختيار «صورتك» بيفتح منتقي
    الصور الأصلي (Android `ACTION_OPEN_DOCUMENT` image/*) عبر قناة
    `odm.app/storage` → `pickWallpaper`، والصورة تنسخ داخل
    `filesDir/wallpapers/` وبنحذف النسخ القديمة.
  - مفاتيح ترجمة عربية/إنجليزية جديدة.
- **إصلاح الوضع الليلي لشيت «تحميل جديد»** (ملاحظة المستخدم):
  - **السبب**: زجاج الوضع الليلي كان `Colors.white` بشفافية 4–9% فقط فوق
    خلفية فاتحة/مزدحمة → يبان كضباب رمادي، وأي نص ورا الشيت يظهر من خلاله؛
    و`barrierColor` كان 0.45 بس.
  - **الحل**: زجاج الوضع الليلي بقى صبغة **كحلي عميق** `#0B1220`
    بشفافية 0.30/0.42/0.56 (subtle/regular/strong) + إطار أبيض أوضح،
    و`OdmGlass.scrimFor(Brightness)` — تعتيم خلف الشيتات 0.72 في الوضع
    الليلي (0.45 في الفاتح) وكل الشيتات (إضافة/مشاركة/مكان الحفظ/طوابير)
    بتستخدمه. **الوضع الفاتح لم يتغير**.
  - **علامة المشاركة**: شيت الإضافة لما ييجي من «مشاركة» بيعرض شريط زجاجي
    «رابط تمت مشاركته من تطبيق آخر» بأيقونة مشاركة.
- **اختبارات**: `test/wallpaper_test.dart` (3 اختبارات: waves/stars/
  fallback)، تحديث `odm_glass_test.dart` و`settings_screen_test.dart`
  و`share_intents_test.dart` — **42 اختبار Flutter ناجح** (كلها في ملف
  واحد) و**113 اختبار Rust ناجح**، `flutter analyze` و`cargo clippy`
  نظيفان (0 تحذيرات).
- **APK**: `app-release.apk` = 28,346,621 بايت (28.3 MB، 23:25) — شامل
  الخلفيات وإصلاح شفافية الوضع الليلي وهدف المشاركة.

### المرحلة 10 (الدفعة 3) — محرك الفيديو: yt-dlp + ffmpeg (يوتيوب/تيك توك/إنستجرام/1000+ موقع) (2026-12-18)
- **المحرك**:
  - **أندرويد**: دمج مكتبة `io.github.junkfood02.youtubedl-android:library:0.18.1`
    + `ffmpeg:0.18.1` (Python + yt-dlp + ffmpeg مضمّنين جوه الـ APK، arm64
    فقط عبر `abiFilters` + `extractNativeLibs=true`). قناة أصلية جديدة
    `odm.app/video` في `VideoSupport.kt`: `status` / `probe` / `download` /
    `cancel` + أحداث `onProgress` (نسبة + ETA). التهيئة الأولى (فكّ ضغط
    Python/yt-dlp) على خيط خلفي مع مؤشر «جاري تجهيز المحرك…».
  - **سطح المكتب**: `VideoEngine` بينفّذ `yt-dlp` من PATH مباشرة (فحص
    `--dump-single-json`، تحميل مع قراءة تقدّم `[download]`، إلغاء بالـ
    process) — ولو مش مثبّت بيظهر «محرك الفيديو غير متاح» مع ملاحظة
    التثبيت.
- **إعدادات جديدة في `AppConfig`** (Rust + Dart): `video_quality`
  (`best|1080|720|480|audio`)، `video_audio_format` (`mp3|m4a|opus|flac`)،
  `video_subtitles`، `video_playlist` — مع `validate_config` واختبار Rust
  جديد. الصفحة: الإعدادات → التنزيلات (اختيار الجودة/الصيغة + سويتشان
  الترجمة وقائمة التشغيل).
- **الواجهة** (`lib/screens/video_screen.dart`):
  - زر زجاجي «تحميل فيديو» في الرئيسية + شاشة الفيديو: لصق/كتابة الرابط،
    فحص، بطاقة معلومات (صورة مصغّرة، عنوان، قناة، مدة)، اختيار الجودة
    (أفضل/1080/720/480/صوت فقط)، صيغة الصوت عند «صوت فقط»، خيارات
    الترجمة (عربي/إنجليزي مدمجة) وقائمة التشغيل.
  - قائمة عمليات التحميل الحيّة (شريط تقدّم + نسبة + الوقت المتبقي +
    إلغاء)، وحالة «دمج الصوت والصورة…»، وعند الاكتمال «فتح الملف» /
    «فتح المجلد». المهام بتفضل شغّالة لو الشاشة اتقفلت (المحرك Singleton).
  - التحميلات بتتحفظ في `…/ODM/Videos` لو «ترتيب تلقائي في مجلدات» مفعّل،
    وإلا في مجلد التحميل الأساسي.
- **مشاركة أندرويد**: مشاركة رابط من موقع فيديو معروف (يوتيوب/تيك توك/
  إنستجرام/تويتر/فيسبوك/فيميو/ساوندكلاود…) بتفتح شاشة الفيديو مباشرة
  بفحص تلقائي للرابط (`isVideoSiteUrl` في `utils/url.dart`) بدل شيت
  الملف العادي — بديل «العلامة العائمة» على الهاتف.
- **ترجمة**: مفاتيح عربية/إنجليزية لكل نصوص الفيديو.
- **اختبارات**: `test/video_test.dart` (7 اختبارات: مواقع الفيديو، وسائط
  yt-dlp، محرك القناة مع تقدّم/اكتمال/إلغاء، شاشة الفيديو من الفحص
  للتحميل) + اختبار إعدادات الجودة/الصيغة — **50 اختبار Flutter ناجح**،
  **114 اختبار Rust ناجح**، `flutter analyze` و`cargo clippy` نظيفان.
- **تهيئة ffmpeg**: لازم `FFmpeg.getInstance().init(...)` جنب `YoutubeDL.init`
  (اتأكدنا من الـ dex إن الاتنين متضمّنين) عشان دمج الصوت+الصورة واستخراج
  الصوت والترجمة يشتغلوا.
- **APK**: `app-release.apk` = 66,649,238 بايت (66.6 MB، 00:19) — arm64 فقط،
  جواه libpython.zip.so (14MB) + libffmpeg.zip.so (35.6MB) + yt-dlp
  (جوه الـ dex) + `extractNativeLibs=true`.
- **إصلاح «محرك الفيديو غير متاح — rd»** (أول تجربة على الجهاز):
  - السبب: R8 (تصغير dex في release) شال كلاس
    `org.apache.commons.compress.archivers.zip.ExtraFieldUtils` (بيتحمّل
    بشكل غير مباشر جوه `ZipFile`)، ففكّ ضغط Python/ffmpeg رمى
    `NoClassDefFoundError: rd` (الاسم المختصر بعد التصغير) وقت التهيئة.
  - الحل: تعطيل `isMinifyEnabled` و`isShrinkResources` في buildType
    release (الـ APK أساسًا معظمه مكتبات native فالتكلفة بسيطة)، مع
    تسجيل class name + stack trace في `filesDir/video_engine_error.log`
    لو حصل خطأ تهيئة تاني.
  - **APK بعد الإصلاح**: `app-release.apk` = 69,665,889 بايت (69.7 MB،
    00:39) — `classes.dex` 8.9MB (غير مصغّر، `ExtraFieldUtils` موجود)،
    و`res/raw/ytdlp` (3.17MB) موجود.

### المرحلة 10.3 (تحديث) — ملاحظات المستخدم بعد أول تجربة (2026-12-19)
- **قسم «الفيديو» مستقل في الإعدادات**: 13 صفحة بدل 12. جودة/صيغة
  الصوت/الترجمة/قائمة التشغيل اتنقلوا من «التنزيلات» لقسم «الفيديو»،
  ومعاهم بطاقة **محرك الفيديو**: الحالة + إصدار yt-dlp + زر
  **«تحديث أدوات الفيديو»** (بينزّل أحدث إصدار من GitHub عبر
  `updateYoutubeDL`) — مفيد لما يوتيوب يرفض التحميل (403).
- **إزالة تكرار اللغة**: «الإقليمي» بقى لتنسيق الأرقام والتواريخ بس؛
  تغيير اللغة في مكان واحد فقط (عام).
- **كل الصيغ**: `probe` بيرجّع قائمة `formats` الكاملة من yt-dlp
  (دقة/امتداد/كوديك/حجم/ملاحظة/bitrate)، وشاشة الفيديو بتعرضها كلها
  (فيديو وصوت، مرتبة) مع إمكانية اختيار صيغة محددة + إلغاء الاختيار.
  الصيغة الفيديو-فقط بتتدمج مع أفضل صوت تلقائيًا (`format+ba/b`).
- **إصلاح 403**: إعادة محاولة تلقائية بـ `--force-ipv4` (مشكلة نطاقات
  IPv6 المعلّمة عند يوتيوب)، ورسالة عربية واضحة + زر تحديث المحرك.
- **نسخة واحدة من التطبيق**: `launchMode` بقى `singleTask` واتشال
  `taskAffinity=""` (كان `singleTop` مع affinity فاضي فكان ممكن يفتح Task
  جديد مع كل مشاركة) — المشاركة الجديدة بتوصل عبر `onNewIntent` لنفس
  النسخة.
- **اختبارات**: `test/video_test.dart` بقى 8 اختبارات (تحديث المحرك +
  اختيار صيغة محددة) واختبارات الإعدادات 13 صفحة + إزالة اللغة من
  الإقليمي — **51 اختبار Flutter ناجح**، analyze/clippy نظيفان.
- **APK النهائي**: `app-release.apk` = 69,676,681 بايت (69.7 MB، 01:12)
  — `launchMode=singleTask` (قيمة 2 في الـ manifest)، من غير
  `taskAffinity`، `extractNativeLibs=true`، وكل الكود الجديد جوه
  `libapp.so`/`classes.dex`.

### المرحلة 10.3 (تحديث 2) — تبسيط إعدادات الفيديو وشاشة الفيديو (2026-12-19)
- **صفحة «الفيديو» في الإعدادات** بقت بطاقة «محرك الفيديو» بس (الحالة +
  الإصدار + زر تحديث الأدوات) — اتشالت منها بطاقات الجودة/صيغة الصوت/
  الترجمة/قائمة التشغيل لأن الاختيار بقى لكل فيديو من شاشة الفيديو نفسه.
- **شاشة الفيديو**: اتشالت شرائح الجودة الجاهزة (أفضل/1080/720/480/صوت
  فقط) وشرائح صيغة الصوت؛ بدلهم قائمة «كل الصيغ المتاحة» متقسمة لمجموعتين
  **«فيديو»** و**«صوت»** بينهم فاصل (Divider) مع عدّاد لكل مجموعة. من غير
  اختيار = بيتحمّل أفضل جودة تلقائيًا (ملاحظة واضحة تحت القائمة).
- **عرض الصيغ**: صفوف الفيديو عنوانها «الدقة · الامتداد» (4320p60 · MP4)
  وتفاصيلها الكوديك/الحجم/الـbitrate من غير تكرار الدقة؛ صفوف الصوت
  جوه مجموعة «صوت» عنوانها الامتداد (M4A/OPUS…) وتفاصيلها الكوديك/الحجم/
  الـbitrate. المجموعتين في قائمة داخلية بارتفاع محدود (340px) عشان زر
  التحميل يفضل قريب.
- **الترجمة وقائمة التشغيل**: لسه مفاتيح في شاشة الفيديو (وبتتذكّر آخر
  اختيار) — الترجمة بتختفي لما تختار صيغة صوت فقط.
- **اختبارات محدّثة**: اختيار صيغة صوت M4A من القائمة وتحميلها كصوت
  (`formatId=140`)، اختيار 1080p MP4 (`formatId=137`)، وصفحة إعدادات
  الفيديو فيها المحرك فقط من غير الجودة/صيغة الصوت — **51 اختبار Flutter
  ناجح**، `flutter analyze` نظيف، 114 اختبار Rust ناجح (بدون تغيير).
- **APK**: `app-release.apk` = 69,675,717 بايت (69.7 MB، 01:55) —
  `launchMode=singleTask`، وكل نصوص/واجهة التحديث جوه `libapp.so`.

### المرحلة 10.3 (تحديث 3) — «تحميل سريع» + تنظيم الصيغ + وضوح الألوان (2026-12-19)
- **«تحميل سريع» (`quick_video_sheet.dart`)**: عند مشاركة رابط فيديو من
  المتصفح (أو الضغط على رابط فيديو من بطاقة الحافظة) بيظهر شيت زجاجي
  مختصر: صورة/عنوان الفيديو + أزرار سريعة **فيديو** (أفضل جودة / 1080p /
  720p) و**صوت** (MP3 / M4A) + زر **«كل الصيغ والخيارات…»** يفتح شاشة
  الفيديو كاملة بكل الصيغ. التحميل بيكمل في المحرك لو الشيت اتقفل.
- **صيغ الصوت**: MP3 وFLAC بقوا أول خيارات مجموعة «صوت» (تحويل بـffmpeg
  من أفضل صوت متاح) مع M4A/Opus الأصليين — لأن يوتيوب مش بيقدّم MP3
  أصلي.
- **تنظيم صيغ الفيديو**: بادج على كل صف فيديو: **«صوت + صورة»** (أخضر)
  لو الصيغة جاهزة، أو **«هيتدمج مع صوت»** (برتقالي) لو فيديو فقط
  وهيتدمج تلقائيًا مع أفضل صوت.
- **وضوح الألوان**: عناوين الصفوف بقت بالأبيض الأساسي والتفاصيل/العدادات
  بـ80% أبيض في الداكن (كانت رمادي غامق غير مقروء على الزجاج).
- **اختبارات**: 54 اختبار Flutter ناجح (منهم `quick_video_test.dart`
  الجديد + تحديث `video_test.dart`)، analyze نظيف، 399 مفتاح ar/en
  متطابق.
- **APK**: `app-release.apk` = 69,688,413 بايت (69.7 MB، 02:22).

### المرحلة 10.3 (تحديث 4) — جودات MP3 و«تحميل سريع» الكاملة (2026-12-19)
- **MP3 بجودات**: شاشة الفيديو بقت تعرض تحويلات MP3 بأربع جودات:
  **320 / 256 / 192 / 128 kbps** (بالعنوان «MP3 · 256 kbps») + FLAC،
  مع تمرير `--audio-quality` الفعلي (320K…) لـ yt-dlp في أندرويد وسطح
  المكتب (`audioQuality` في `VideoEngine` و`VideoSupport.kt`).
- **«تحميل سريع»**: أزرار الفيديو بقت **أفضل جودة / 4K (لو المصدر فيه
  2160p) / 1080p / 720p / 480p / 320p**، وأزرار الصوت **MP3 320 / 256 /
  192 / 128** + M4A. خيارات الجودة الجديدة (`2160/320`) اتضافت في
  فحص الارتفاع في `VideoSupport.kt` و`downloadArgs`.
- قائمة الصيغ في شاشة الفيديو بقت `SingleChildScrollView` (كل الصفوف
  مبنية، التمرير جوه إطار 340px).
- شيت المشاركة فاضي مكانه: أندرويد مش بيسمح لتطبيق يرسم فوق شاشة
  المشاركة بتاعة النظام؛ الشيت بيظهر فوق ODM نفسه فورًا بعد اختيار
  التطبيق — وده أقصى الممكن.
- **اختبارات**: 54 اختبار Flutter ناجح (اختبار جودات MP3 256k + أزرار
  الجودات الجديدة و4K)، analyze نظيف.
- **APK**: `app-release.apk` = 69,690,405 بايت (69.7 MB، 02:51).

### المرحلة 10.3 (تحديث 5) — إصلاح «فتح المجلد» واسم التطبيق الكامل (2026-12-19)
- **فتح المجلد (أندرويد)**: `openFolder` في `MainActivity.kt` بقى:
  تطبيع المسار (شيل `//` و`/sdcard` و`/storage/self/primary`)، يجرّب
  `ACTION_VIEW` بنوع `vnd.android.document/directory`، وبعده
  `resource/folder` لمديري ملفات OEM، ولو مفيش تطبيق بيستقبل الاتنين
  يفتح **منتقي المجلدات** (`ACTION_OPEN_DOCUMENT_TREE` بـ`EXTRA_INITIAL_URI`
  على نفس المجلد) كبديل مضمون، وأخيرًا إعدادات التخزين — فمفيش «مافيش
  استجابة» تاني. المسارات الخاصة بالتطبيق بتفتح `primary:Download`.
- **رسائل الخطأ في شاشة الفيديو والشيت السريع**: بطاقة مهمة الفيديو كانت
  بتتجاهل نتيجة/خطأ فتح المجلد؛ دلوقتي بتعرض SnackBar بنفس رسائل
  `download_card` (`no_app_for_folder` / `open_folder_failed`).
- **اسم التطبيق**: `android:label` بقى **«Our Download Manager»** بالاسم
  الكامل (كان «ODM») — يظهر في المشغل والتطبيقات الحديثة والإشعارات.
- Flutter analyze نظيف و54 اختبارًا ناجحًا (بدون تغيير في الاختبارات).
- **APK**: `app-release.apk` = 69,692,197 بايت (69.7 MB، 03:39).

### المرحلة 10.3 (تحديث 6) — فتح المجلد في وضع التصفح + متصفح مجلدات داخلي (2026-12-19)
- **سبب المشكلة**: على HyperOS/MIUI فلاتر `ACTION_VIEW` لمجلد مبتقبلش،
  فالبديل القديم (`ACTION_OPEN_DOCUMENT_TREE`) كان بيفتح شاشة الاختيار
  «استخدام هذا المجلد» — مش فتح للمجلد.
- **الحل في `MainActivity.openFolder`**: اتشال منتقي المجلدات خالص؛
  المحاولات بقت: `ACTION_VIEW` بنوع `vnd.android.document/directory` ثم
  `resource/folder` (عام)، وبعدين **تشغيل `FilesActivity` صراحةً** لحزم
  `com.google.android.documentsui` و`com.android.documentsui` (نفس كلاس
  `com.android.documentsui.files.FilesActivity`) — الاستدعاء الصريح بيتخطى
  فلاتر الـOEM ويفتح وضع التصفح العادي. لو كل المحاولات فشلت بيرجع
  `false` بهدوء.
- **متصفح مجلدات داخلي (`FolderScreen`)**: بديل مضمون بدل منتقي النظام —
  شاشة زجاجية بنفس التصميم فيها اسم المجلد ومساره، عدّاد ملفات، قائمة
  بالأيقونات حسب النوع والحجم مرتّبة بالأحدث، والضغط على أي ملف
  بيفتحه بـ`OdmFileOpener.openFile`. بتفتح تلقائيًا من بطاقة التحميل
  ومهمة الفيديو والشيت السريع لو `openFolder` رجّع `false`.
- **نصوص جديدة** ar/en: `folder_empty`, `folder_hint`, `folder_files_count`,
  `folder_error` (parity كامل).
- **اختبار جديد**: `test/folder_screen_test.dart` (عرض الملفات والأحجام
  والعدّاد وفتح ملف بالضغط) — **55 اختبار Flutter ناجح**، analyze نظيف.
- **APK**: `app-release.apk` = 69,706,201 بايت (69.7 MB، 12:53).

### المرحلة 10.3 (تحديث 7) — إصلاحات تجربة الفيديو والخلفية واختيار مدير الملفات (2026-12-19)
- **مفيش بحث مزدوج للفيديو**: الشيت السريع بيسلّم نتيجة الفحص (`initialInfo`)
  لشاشة الفيديو لما تدوس «كل الصيغ والخيارات…»، فالشاشة الكبيرة بتعرض
  الصيغ فورًا من غير ما تنادي yt-dlp تاني (اختبار جديد يتأكد أن عدد
  الـprobe = 1).
- **تحميلات الفيديو ظاهرة في الصفحة الرئيسية**: بطاقة مهمة الفيديو اتنقلت
  لـ`widgets/video_task_card.dart` (`VideoTaskCard`) وبقت تُعرض في قائمة
  التحميلات الرئيسية مع تحميلات المحرك العادية، بنفس الفلترة (الكل/بيتحمّل/
  مكتمل/فشل/ملغى) والبحث (العنوان/الرابط/اسم الملف) والعدّادات وشريط
  العمليات النشطة. فيه اختبار جديد `test/video_in_main_list_test.dart`.
- **«فتح المجلد» = اختيار مدير الملفات**: `MainActivity.openFolder` بقى
  يجمع كل التطبيقات اللي تقدر تفتح المجلد (`ACTION_VIEW` بنوع
  `vnd.android.document/directory` + `resource/folder` + نشاط تصفح
  DocumentsUI الصريح) ويعرض **منتقي النظام «افتح باستخدام»**
  (`Intent.createChooser` + `EXTRA_INITIAL_INTENTS`) — المستخدم يختار
  مدير الملفات اللي يحبه بدل ما يتفرض عليه Google Files. لو مفيش أي
  مدير ملفات متاح بيرجع `false` فيفتح المتصفح الداخلي. أضفنا `<queries>`
  للأغراض دي في الـManifest.
- **التحميل يكمل في الخلفية**: `DownloadService` (Foreground Service نوع
  `dataSync` + إشعار دائم + Partial Wake Lock) بيتشغّل طول ما فيه تحميل
  نشط (فيديوهات yt-dlp أو تحميلات المحرك) وبيقفل لما آخر تحميل يخلص —
  عبر قناة `odm.app/background` و`BackgroundKeepAlive` في Dart. ده يمنع
  HyperOS/Android من تجميد التطبيق أو قتل عمليات yt-dlp/ffmpeg لما تخرج
  من البرنامج، فمبقاش التحميل يفشل ويرجع يحتاج إعادة يدوية. أضفنا صلاحيات
  `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_DATA_SYNC`, `WAKE_LOCK`,
  `POST_NOTIFICATIONS` (طلب إذن الإشعارات مرة واحدة عند أول تحميل).
- **الاختبارات**: **57 اختبار Flutter ناجح**، analyze نظيف.
- **APK**: `app-release.apk` = 69,712,005 بايت (69.7 MB، 13:42).

### المرحلة 10.3 (تحديث 8) — تجاوز حظر Play Protect الوهمي على التحديث 7 (2026-12-19)
- **المشكلة**: عند محاولة تثبيت تحديث 7 ظهرت شاشة Play Store:
  «تم حظر تطبيق ضار — Our Download Manager — قد يكون هذا التطبيق ضارًا»
  وزر «التثبيت على أي حال» معطّل. ده **إنذار كاذب** من Google Play
  Protect (مش فيروس): الحكم بيبقى مرتبط بملف الـAPK نفسه، وتحديث 7 كان
  أول إصدار يضيف خدمة خلفية (Foreground Service) + `WAKE_LOCK` +
  `POST_NOTIFICATIONS` جنب قدرة التطبيق على تثبيت ملفات APK
  (`REQUEST_INSTALL_PACKAGES`) — تركيبة أعطت الـclassifier انطباع «dropper»
  (زي حالة NOVA المعروفة: شيل `REQUEST_INSTALL_PACKAGES` خلى الفحص
  «safe»؛ إحنا مش قادرين نشيلها لأن تثبيت APK ميزة أساسية).
- **العلاج في تحديث 8**:
  - شيلنا `android.permission.WAKE_LOCK` وكود الـPartial Wake Lock من
    `DownloadService` (أسقطنا `PowerManager`/`WakeLock` تمامًا).
  - الخدمة فضلت Foreground Service مبسطة بنوع `dataSync` + إشعار دائم
    فقط (`FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_DATA_SYNC`,
    `POST_NOTIFICATIONS`) — كفاية لمنع HyperOS من تجميد العملية وقت
    الخلفية، مع أقل سطح صلاحيات/APIs جديد.
  - رفعنا الإصدار: `pubspec.yaml` → `version: 0.1.1+2`
    (`versionName 0.1.1`, `versionCode 2`) فبقى ملف جديد بهوية إصدار
    جديدة بدل إعادة استخدام `0.1.0+1`.
  - نفس إصلاحات تحديث 7 الأربعة موجودة (بدون probe مزدوج، مهام الفيديو
    في القائمة الرئيسية، منتقي مدير الملفات، التحميل في الخلفية).
  - نفس مفتاح التوقيع (debug) عشان التحديث يتثبت فوق النسخة الحالية
    من غير إلغاء تثبيت.
- **ملاحظة**: لو Play Protect لسه بيحظر (الحكم أحيانًا بيكون حساس
  لتغييرات صغيرة جدًا): الحل المؤقت هو إيقاف «فحص التطبيقات باستخدام
  Play للحماية» من Play Store → الملف الشخصي → Play للحماية → الإعدادات،
  تثبيت الـAPK ثم إعادة التفعيل؛ الحل الدائم لو تكرر: استئناف Google
  (Play Protect appeal) أو الانتقال لمفتاح توقيع release خاص (يتطلب
  إلغاء تثبيت مرة واحدة).
- **الاختبارات**: **57 اختبار Flutter ناجح**، analyze نظيف.
- **APK**: `app-release.apk` = 69,711,657 بايت (69.7 MB، 14:05)،
  ونسخة بنفس الـhash في `/sdcard/Download/ODM-0.1.1.apk`
  (SHA-256: `2104fd96…807362`).

### المرحلة 10.3 (تحديث 9) — إصلاح خطأ 404 في الفيديو + تحديث أدوات الفيديو (2026-12-19)
- **سبب خطأ 404 في الفيديو**: يوتيوب بقى بيقدّم صيغ HLS (`m3u8` من
  `manifest.googlevideo.com`، صيغ `visionos` زي `605`/`230`) جنب صيغ
  `https` العادية، والتطبيق كان بيعرضها من غير تمييز. الصيغة `605`
  اللي اخترتها (360p · MP4 vp09) كانت m3u8، والطلب عليها بيرجع
  `HTTP Error 404` على شبكات كثيرة (مشكلة معروفة في yt-dlp).
  - `VideoSupport.kt` بقى يبعت `protocol` لكل صيغة (من `manifestUrl`/
    `url`: لو فيها `m3u8`/`/hls` تبقى HLS وإلا https).
  - `VideoFormatInfo` زوّد `protocol` + `isHls`، و`_parseFormats`
    بيخفي صيغ الـHLS من القوائم ما دام فيه بديل https لنفس النوع
    (فيديو/صوت)؛ لو المصدر HLS فقط بتفضل ظاهرة.
  - **تحميل احتياطي**: أي اختيار لصيغة فيها فيديو من غير صوت بيدمج مع
    `ba[protocol^=https][ext=m4a]` (صوت DASH) بدل HLS؛ كل محددات
    الجودة التلقائية (320/480/720/1080/2160) بتفضّل `protocol^=https`
    الأول، والصوت كذلك `ba[protocol^=https]`.
  - **إعادة محاولة**: لو التحميل فشل بـ403 أو 404/Not Found (زي خطأ
    الصوت أو رابط منتهي)، بيتعاد مرة تلقائيًا مع `--force-ipv4`
    (استخراج روابط جديدة + IPv4)؛ ولو لسه فشل بيظهر تلميح عربي
    للإعدادات ← الفيديو أو تجربة صيغة/شبكة تانية.
- **سبب فشل «تحديث أدوات الفيديو»**: محدّث المكتبة كان بيسأل
  `api.github.com` (عرضة للـrate limit على شبكات الموبايل المشتركة)
  بدون timeout، وبعدين ينزّل بـ5s/10s timeout، فأي فشل بيطلع
  «failed to update youtube-dl» من غير سبب.
  - استبدلنا التحديث بتنفيذ خاص في `VideoSupport.kt`:
    - يجيب آخر إصدار من تحويل `github.com/yt-dlp/yt-dlp/releases/latest`
      (من غير GitHub API نهائيًا).
    - ينزّل `releases/latest/download/yt-dlp` بمتابعة تحويلات يدوية
      (حد 6)، timeout اتصال 15ث وقراءة 30ث، ومحاولتين مع مهلة بينهم.
    - **يتحقق** إن الملف zipapp صالح ويقرأ `__version__` من
      `yt_dlp/version.py` جوه الملف قبل الاستبدال.
    - استبدال ذرّي (`yt-dlp.new` → rename) جوه
      `noBackupFilesDir/youtubedl-android/yt-dlp/`، ومزامنة
      SharedPreferences (`dlpVersion`/`dlpVersionName`).
    - `engineVersion()` بيقرأ الإصدار الفعلي من الملف على القرص.
    - لو أحدث إصدار متثبت أصلًا بيرجع «محدّث بالفعل» بدون تنزيل.
    - أي فشل بيتسجل في `filesDir/video_engine_error.log` وبيرجع
      للواجهة بسبب مختصر واضح بالعربي.
- **اختبارات جديدة** (5): تفضيل HTTPS للصوت والمحددات، إخفاء HLS من
  نتيجة الـprobe لما فيه https، الإبقاء عليها لو HLS فقط، وعدم عرض
  صف HLS في `VideoScreen`. **الإجمالي: 62 اختبار Flutter ناجح**،
  analyze نظيف.
- **الإصدار**: `pubspec.yaml` → `version: 0.1.2+3` (نفس مفتاح التوقيع).
- **APK**: `app-release.apk` = 69,716,441 بايت (69.7 MB، 16:39)،
  ونسخة بنفس الـhash في `/sdcard/Download/ODM-0.1.2.apk`
  (SHA-256: `c9fff005…19621c`).

### المرحلة 10.3 (تحديث 10) — «تحديث أدوات الفيديو» يكتشف المحدّث بالفعل ولا يفشل (2026-12-19)
- **المشكلة**: بعد تحديث 9، زر «تحديث أدوات الفيديو» طلع خطأ
  «الملف اللي نزل من GitHub مش نسخة yt-dlp صالحة» مع إن المحرك على
  الجهاز كان محدّث أصلًا `2026.12.12` (المستخدم بيثبّت فوق النسخة
  القديمة من غير إلغاء تثبيت، فملف yt-dlp المحدّث في
  `noBackupFilesDir` بيفضل موجود). يعني `latestTag()` (طلب HEAD
  واحد) فشل على شبكة الموبايل → التطبيق نزّل الأصل → الملف اللي
  وصل كان صفحة/ملف ناقص → الفحص فشل بدل ما يقول «محدّث بالفعل».
- **العلاج في `VideoSupport.kt`**:
  - `latestInfo()` بثلاث طرق لإيجاد آخر إصدار: HEAD لتحويل
    `releases/latest`، ثم GET مع متابعة التحويل وقراءة الـURL النهائي،
    وأخيرًا GitHub API `/repos/yt-dlp/yt-dlp/releases/latest` (وبيجيب
    رابط الأصل المباشر كمان).
  - لو الإصدار المثبت = آخر إصدار → `ALREADY_UP_TO_DATE` فورًا من غير
    أي تنزيل. ولو التنزيل نجح وإصداره نفس المثبت → `ALREADY_UP_TO_DATE`
    كذلك بدون استبدال.
  - `downloadTo` بقى أقوى: 3 محاولات مع تباعد،
    `Accept-Encoding: identity` + `Accept: application/octet-stream`،
    فحص `Content-Type` (لو صفحة HTML → سبب واضح + أول بايتات الصفحة)،
    فحص طول الملف الفعلي مقابل `Content-Length` وحد أدنى 500KB،
    ومتابعة حتى 8 تحويلات.
  - مرشحات التنزيل: `/releases/latest/download/yt-dlp`، ثم
    `/releases/download/<tag>/yt-dlp`، ثم رابط الأصل من الـAPI.
  - كل محاولة فاشلة بتتسجل في `filesDir/video_engine_error.log`
    (الرابط، السبب، حجم الملف، أول بايتاته)، والرسالة للمستخدم بتقول
    إن المحرك المثبت شغّال مع أقصر سبب.
- **الواجهة**: `VideoEngine.lastUpdateStatus` جديد + مفتاح
  `video_update_up_to_date` (ar/en parity) — بطاقة الإعدادات بتعرض
  «أدوات الفيديو محدّثة بالفعل (2026.12.12)» بدل رسالة الخطأ، و
  «أدوات الفيديو اتحدّثت (2026.12.12)» بعد تحديث حقيقي. شاشة الفيديو
  بتضيف عنوان «تعذّر تحديث أدوات الفيديو» قبل السبب. (الإنجليزية
  `video_update_done` بقت «Video tools updated.»).
- **الاختبارات**: **64 اختبار Flutter ناجح** (+2: حالة
  `ALREADY_UP_TO_DATE` ووصول سبب فشل التحديث من الـnative)، analyze
  نظيف.
- **الإصدار**: `pubspec.yaml` → `version: 0.1.2+4` (نفس مفتاح التوقيع).
- **APK**: `app-release.apk` = 69,719,877 بايت (69.7 MB، 17:39)،
  ونسخة بنفس الـhash في `/sdcard/Download/ODM-0.1.2.apk`
  (SHA-256: `a109b0cc…511678`).

### المرحلة 10.3 (تحديث 11) — السبب الحقيقي لفشل التحديث + تثبيت الإصدار على 0.0.1 (2026-12-19)
- **الدليل من لقطات المستخدم**: الملف اللي نزل من GitHub كان **سليم 100%**:
  حجمه 3,080,686 بايت (نفس أصل yt-dlp 2026.12.12 بالظبط)، وأول
  بايتاته `#!/usr/bin/env python3` ثم `PK\x03\x04`، والنوع
  `application/octet-stream` — ومع ذلك اعتباره التطبيق «ملف غير صالح».
- **السبب الحقيقي**: yt-dlp zipapp = سطر shebang
  (`#!/usr/bin/env python3\n`، 23 بايت) متقدّم على ZIP عادي.
  `java.util.zip.ZipFile` في أندرويد (libziparchive) بيفتح الـcentral
  directory عند الإزاحة المخزنة جوه الأرشيف من غير ما يحسب الـshebang،
  فيرفض الأرشيف. نسخة الـJDK على الكمبيوتر بتتعامل مع الـpreamble،
  فكانت الاختبارات والفحص على الكمبيوتر بينجحوا. النتيجة على الجهاز:
  `current` كان `null` دايمًا → مفيش مقارنة «محدّث بالفعل»، وكل تنزيل
  سليم كان بيترفض، حتى لو المحرك شغّال ومحدّث.
- **العلاج**: `versionFromZip` بقى يلاقي أول `PK\x03\x04`، ينسخ من
  الإزاحة دي لملف مؤقت عادي، يفتحه بـ`ZipFile` ويقرأ
  `yt_dlp/version.py`؛ ولو الملف عادي (offset = 0) يفتحه مباشرة.
  اتأكدنا على الكمبيوتر إن النسخ من الإزاحة 23 بيقرأ
  `__version__ = '2026.12.12'` صح.
- **رسالة الخطأ** بقت قصيرة ومفيدة (بدون روابط/بايتات في وش
  المستخدم): «المحرك المثبّت (X) شغّال، لكن تعذّر تنزيل نسخة جديدة من
  GitHub… التفاصيل في سجل محرك الفيديو»، والتفاصيل الكاملة بتتسجل في
  `video_engine_error.log`.
- **الإصدار**: بطلب المستخدم، `versionName` رجع ثابت على **0.0.1
  (بيتا)** وبيزيد `versionCode` فقط: `version: 0.0.1+5`
  (كان `0.1.2+4`). هيفضل 0.0.1 لغاية أول إصدار مستقر.
- **الاختبارات**: 64 اختبار Flutter ناجح، analyze نظيف.
- **APK**: `app-release.apk` = 69,719,785 بايت (69.7 MB، 19:01)،
  ونسخة بنفس الـhash في `/sdcard/Download/ODM-0.0.1.apk`
  (SHA-256: `1c0cc8a6…4e509e`)، الإصدار `0.0.1` (versionCode 5).

### المرحلة 10.3 (تحديث 12) — تحكم كامل في تحميل الفيديو: إيقاف مؤقت/استكمال/إلغاء/إعادة محاولة + حفظ المهام (2026-12-19)
- **طلب المستخدم**: تحميل الفيديو مكنش فيه إيقاف مؤقت ولا إلغاء ولا إعادة
  تحميل؛ لو فيديو كبير وقف في النص مكنش فيه طريقة يكمّل أو يعيد أو يلغي.
- **الحالة الجديدة `VideoTaskStatus.paused`**: المهام النشطة بقت فيها زرار
  **«إيقاف مؤقت»** وزرار **«إلغاء»**؛ المتوقفة فيها **«استكمال»** +
  **«إلغاء»**؛ الملغية فيها **«استكمال»**؛ والفاشلة فيها **«إعادة المحاولة»**
  (مع سبب الفشل). الكارت المشترك `VideoTaskCard` والشيت السريع
  `quick_video_sheet.dart` الاتنين بيعرضوا نفس الأزرار.
- **أندرويد (youtubedl-android)**: قناة `odm.app/video` اكتسبت أمر `pause`:
  بيعلّم المهمة كمتوقفة ويقتل عملية yt-dlp من غير ما يمسح ملفات `.part`،
  والـ`download` بيرجع خطأ `paused` (مش `cancelled`) عشان الواجهة تفرّق.
  الاستكمال بينادي `download` تاني بنفس الإعدادات مع `--continue`،
  وyt-dlp بيكمّل من الملف الجزئي.
- **سطح المكتب**: `pause` بيوقف عملية yt-dlp، و`downloadArgs` زاد
  `--continue`، والاستكمال/الإلغاء شغالين بنفس المنطق.
- **حفظ المهام عبر إعادة التشغيل**: `VideoEngine.attachStorage(dataDir)`
  بيحفظ المهام في `video_tasks.json` (كتابة متسلسلة على ملف مؤقت ثم
  rename عشان التحديثات السريعة ما تخربش بعضها)، وبيسترجعها في
  `main.dart`؛ أي مهمة كانت شغالة وقت قتل التطبيق بترجع **متوقفة** عشان
  المستخدم يكمّلها. المهام المتوقفة/الملغية/الفاشلة بتظهر في الفلاتر
  والعدادات الرئيسية (فلتر «متوقف» بقى بيشمل فيديوهات).
- **الإصدار**: `version: 0.0.1+6` (`versionName 0.0.1` بيتا، `versionCode 6`).
- **الاختبارات**: **67 اختبار Flutter ناجح** (+3: JSON/استرجاع المتوقف
  و`--continue`، دورة إيقاف/استكمال/إلغاء/إعادة محاولة، والحفظ والاسترجاع
  بعد إعادة التشغيل)، analyze نظيف.
- **APK**: `app-release.apk` = 69,731,321 بايت (69.7 MB، 19:56)،
  ونسخة بنفس الـhash في `/sdcard/Download/ODM-0.0.1.apk`
  (SHA-256: `843638c7…fecec2d`)، الإصدار `0.0.1` (versionCode 6).

### المرحلة 10.3 (تحديث 13) — «تحديث التحميل» و«إعادة التحميل» والمجلد لمهام الفيديو (2026-12-19)
- **ملاحظة المستخدم بعد تجربة تحديث 12**: الإيقاف المؤقت والاستكمال
  شغّالين والملف نزل بعد الاستكمال، لكن الكارت أثناء التحميل كان فيه
  زرارين بس: «إيقاف مؤقت» و«إلغاء» — مفيش «تحديث» ولا «إعادة تحميل»
  ولا وصول للمجلد.
- **شريط إجراءات موحّد `VideoTaskActions`** (في `video_task_card.dart`،
  مستخدم في الكارت والشيت السريع) بيعرض حسب الحالة:
  - أثناء التحميل: **إيقاف مؤقت**، **تحديث التحميل**، **إعادة التحميل**،
    **إلغاء**، **المجلد**.
  - متوقف مؤقتًا: **استكمال**، **إعادة التحميل**، **إلغاء**، **المجلد**.
  - ملغي: **استكمال**، **إعادة التحميل**، **المجلد**، **إزالة**.
  - فشل: **إعادة المحاولة**، **إعادة التحميل**، **المجلد**، **إزالة**.
  والأزرار بقت في صف `Wrap` لوحدها تحت شريط التقدم فمفيش ازدحام/قص.
- **«تحديث التحميل» (`VideoEngine.refreshTask`)**: يوقف عملية yt-dlp
  الحالية ويعيد تشغيلها فورًا بنفس الملفات الجزئية (لو التحميل اتعلّق
  أو الاتصال قطع) — من غير ما يضيع التقدم. لو المهمة متوقفة/فاشلة
  بيعمل استكمال عادي.
- **«إعادة التحميل» (`VideoEngine.redownload`)**: يبدأ من الأول تمامًا؛
  بيسأل تأكيد الأول («هيبدأ التحميل من الأول ويشيل التقدم الحالي»)؛
  على أندرويد بيتبعت `fresh=true` فيضيف `--no-continue`
  و`--force-overwrites`، وعلى سطح المكتب نفس الخيارات بدل `--continue`.
  لو المهمة شغالة بيوقف المحاولة الحالية ثم يبدأ محاولة جديدة.
- **حماية من نتائج المحاولات القديمة**: كل محاولة ليها رقم
  (`_attempts`)؛ أي إشارة/نتيجة متأخرة من عملية سابقة بتتجاهل فمش
  بتكتب فوق حالة المحاولة الجديدة.
- **الإصدار**: `version: 0.0.1+7` (`versionName 0.0.1` بيتا،
  `versionCode 7`).
- **الاختبارات**: **68 اختبار Flutter ناجح** (+1: تحديث التحميل أثناء
  الشغل، إعادة التحميل من متوقف ومن نشط وأعلام `fresh` على أندرويد
  وسطح المكتب)، analyze نظيف.
- **APK**: `app-release.apk` = 69,735,505 بايت (69.7 MB، 20:40)،
  ونسخة بنفس الـhash في `/sdcard/Download/ODM-0.0.1.apk`
  (SHA-256: `16ca76a3…811f96`)، الإصدار `0.0.1` (versionCode 7).

### المرحلة 10.3 (تحديث 14) — «إزالة» بتحذف الملفات من مجلد التحميل و«إلغاء» بينضّف الجزئيات (2026-12-19)
- **ملاحظات المستخدم بعد تجربة تحديث 13**:
  1. بعد «إلغاء» التحميل بيظهر زرار **«إخفاء»**؛ المفروض يكون
     **«إزالة»**.
  2. الضغط على «إخفاء» شال المهمة من شاشة التطبيق بس **الملف**
     فضل موجود في `Download/ODM/Videos` (وكمان ملفات `.part`
     والـfragments من التحميلات الملغية).
- **تسمية وأزرار**: `video_remove` بقت **«إزالة» / Remove**؛ كارت
  الفيديو الملغي/الفاشل/المتوقف فيه زرار «إزالة» واضح. علامة X في
  رأس الكارت بقت للمهام المكتملة فقط (إخفاء من القائمة بدون مسح
  الملف، والتلميح «إخفاء من القائمة»)، ومهام الفيديو غير المكتملة
  مالهاش إخفاء صامت.
- **«إلغاء» = إيقاف + تنظيف**: إلغاء تحميل نشط (أو ملغي لمهمة
  متوقفة) بيمسح كل ملفات المهمة من مجلد الحفظ: الملف النهائي،
  `.part`، `.f<N>.mp4.part`، شظايا HLS `.part-Frag*`، `.ytdl`...
  الإيقاف المؤقت لسه بيحتفظ بالملفات الجزئية للاستكمال.
- **«إزالة» بتحذف الملفات**: `removeTask(id, deleteFiles: true)`
  بتشيل المهمة من القائمة وبتمسح كل ملفاتها من مجلد الحفظ.
  إزالة المهام المكتملة من القائمة (X) لسه بتسيب الملف زي ما هو.
- **إزاي التطبيق بيعرف ملفات المهمة؟**
  - **أندرويد (`VideoSupport.kt`)**: بياخد snapshot لمجلد الحفظ قبل
    تشغيل yt-dlp (المسار + mtime + الحجم)، وبعد التشغيل/الإيقاف/
    الإلغاء/الفشل يجيب الملفات اللي اتغيرت ويرجّعها في
    `owned`/`details.files`؛ Dart بيخزنها في `task.ownedFiles`
    (محفوظة في `video_tasks.json`).
  - **Dart**: كل مهمة بقت بتخزن `videoId` (من نتيجة الفحص
    `info.id`)؛ وعند الإلغاء/الإزالة بيدور في مجلد الحفظ على أي
    ملف اسمه فيه `[videoId]` ويمسحه — فبيغطي الملفات النهائية
    والجزئية حتى بعد إعادة تشغيل التطبيق. للمهام القديمة اللي
    محفوظة من إصدارات سابقة (من غير `videoId`) بيستخرج الـid من
    رابط يوتيوب (`watch?v=` / `youtu.be/` / `shorts/`)؛ فلو عندك
    مهام ملغية قديمة اضغط «إزالة» مرة واحدة وهتنضّف الملفات
    المتبقية. الملفات اللي مالهاش علاقة بالمهمة مش بتتمس.
- **سطح المكتب**: نفس الفكرة — `_newFiles(includePartials: true)`
  بتسجّل `.part` في `ownedFiles`، والإلغاء/الإزالة بيمسحوا الملفات.
- **الإصدار**: `version: 0.0.1+8` (`versionName 0.0.1` بيتا،
  `versionCode 8`).
- **الاختبارات**: **69 اختبار Flutter ناجح** (+1: إلغاء مهمة نشطة
  بيمسح النهائي/`.part`/الـfragments وسايب ملف فيديو تاني؛ إلغاء
  متوقفة بيمسح الجزئي؛ «إزالة» من متوقفة بتمسح الجزئي وتشيل
  المهمة)، analyze نظيف.
- **APK**: `app-release.apk` = 69,737,741 بايت (69.7 MB، 00:00)،
  ونسخة بنفس الـhash في `/sdcard/Download/ODM-0.0.1.apk`
  (SHA-256: `d8ea7616…35a05b`)، الإصدار `0.0.1` (versionCode 8).

### المرحلة 10.3 (تحديث 15) — تجهيز توقيع الإصدار بمفتاح `my-release-key.jks` (2026-12-19)
- **الهدف**: المستخدم أنشأ `my-release-key.jks` محليًا وعايز يوقّع
  بيه نسخ الإصدار، وهو اللي هيكتب الباسوردات والمسار بنفسه —
  ممنوع أي سر يتخزن في الكود أو المستودع.
- **`android/app/build.gradle.kts`**:
  - بيقرأ `android/key.properties` لو موجود (نفس مكان `android/key.properties.example`)
    ويحمّل `storeFile`/`storePassword`/`keyAlias`/`keyPassword`.
  - لو الملف **مش موجود**: البناء يكمّل عادي بتوقيع الـdebug
    (الـpipeline ما بيقفش قبل ما تجهّز المفتاح).
  - لو الملف **موجود بس ناقص/فاضي**: البناء يفشل برسالة واضحة
    تشرح الحقول الناقصة — عشان ما ينشحنش APK بتوقيع debug بالغلط.
  - لو الملف **كامل**: يتعمل `signingConfigs["release"]` ويستخدمه
    `buildTypes.release`؛ `storeFile` يقبل مسار مطلق أو نسبي
    (النسبي بيتحل من `android/` ثم من مجلد `app/`).
  - `isMinifyEnabled = false` و`isShrinkResources = false` زي ما هما.
- **`android/key.properties.example`**: قالب جاهز فيه شرح
  وتحذير إن ضياع الـ`.jks`/باسورده = استحالة تحديث التطبيق لاحقًا،
  وإن التحويل من توقيع الـdebug للتوقيع الجديد محتاج **إزالة التطبيق
  مرة واحدة** (ملفات التحميل تفضل، لكن إعدادات التطبيق وقائمة
  التحميلات بتضيع). `key.properties` و`*.jks` و`*.keystore` متجاهلين
  في `android/.gitignore`.
- **الاختبارات**:
  - بناء بدون `key.properties` → نجح، والتوقيع `CN=Android Debug`
    (SHA-256 `0ad228b5…`).
  - بناء مؤقت بـ`key.properties` ومفتاح اختبار في `/tmp` →
    نجح، و`apksigner` أكّد التوقيع `CN=ODM Test` (SHA-256 `fae643a1…`)،
    ثم حُذف المفتاح والملف وأُعيد البناء ورجع توقيع الـdebug بنفس
    الـhash القديم — فمفيش أي أثر للمفتاح التجريبي.
- **اللي المستخدم يعمله**: ينسخ `key.properties.example` لـ`key.properties`
  في نفس المجلد، يحط الباسوردات و`keyAlias` والمسار للملف
  `my-release-key.jks`، ثم `sh scripts/build-apk.sh release`، وبعدها
  (اختياريًا) يتأكد بـ`apksigner verify --print-certs`. أول تثبيت
  للنسخة الجديدة لازم إزالة التطبيق القديم مرة واحدة.
- **الملفات**: `build.gradle.kts` + `key.properties.example` فقط؛
  **مفيش تغيير في كود التطبيق** فالإصدار لسه `0.0.1+8` والاختبارات
  الـ69 ناجحة والـAPK نفس نسخة تحديث 14 بالـhash
  `d8ea7616cbd07dba63e76710e43a710302824ad707758c56ca2982754535a05b`
  (69,737,741 بايت) ومفيش داعي لتحديث `/sdcard/Download/ODM-0.0.1.apk`.

### المرحلة 10.3 (تحديث 16) — إكمال شاشة «إضافة تحميل»: حد السرعة + البصمة + الديبريد (2026-12-20)
- **ليه دلوقتي**: ده كان البند الناقص الوحيد في ترتيب الواجهة المعتمد لشاشة
  «إضافة تحميل» (كان `[~]` في القسم 7: «باقي: حد السرعة + checksum +
  ديبريد + probe»؛ الفحص `probe` كان خلص في 9.2).
- **«خيارات متقدمة»** مطوية افتراضيًا تحت زر في شيت إضافة التحميل:
  - **حد السرعة لكل تحميل**: شرائح «افتراضي» (يتبع إعدادات التطبيق) /
    «بدون حد» / 256KB/s / 512KB/s / 1MB/s / 2MB/s / 5MB/s / 10MB/s.
    «بدون حد» بيتبعت للمحرك `Some(0)` عشان يتجاوز أي حد افتراضي في
    الإعدادات (المحرك يعتبر 0 = بلا حدود). اتصلحت كمان `DownloadsController.start`:
    كان بيحوّل 0 لـ`null` فكان المحرك يرجع للحد العام.
  - **التحقق من البصمة (اختياري)**: اختيار الخوارزمية SHA-256 (افتراضي) /
    SHA-1 / MD5 / CRC-32 + خانة hex مع تحقق من الطول والأحرف قبل البدء؛
    ولو لصقت `algo:hex` (مثل `md5:...` أو `0x...`) الخوارزمية بتتبدل تلقائيًا.
    البصمة بتتسلم للمحرك `ALGO:HEX` والمحرك يتحقق منها قبل إظهار الملف
    النهائي (عدم التطابق = فشل المهمة).
  - **الديبريد (اختياري)**: سويتش + 5 خدمات (Real-Debrid / AllDebrid /
    Premiumize / TorBox / Mega-Debrid) + خانة مفتاح API مخفية (**مش بتتحفظ**).
    عند البدء بيحوّل رابط الاستضافة لرابط مباشر قبل التحميل، ولو الخدمة
    رجّعت اسم ملف بيُستخدم لو المستخدم مسابش خانة الاسم فاضية. فشل الديبريد
    بيظهر رسالة واضحة والشيت يفضل مفتوح لتصحيح المفتاح.
- **جانب Rust (الجسر)**:
  - `crates/odm-bridge/Cargo.toml`: إضافة اعتماد `odm-debrid`.
  - `bridge_debrid_unrestrict(service, api_key, link) -> String` (JSON فيه
    `url`/`filename`/`filesize`) عبر `DebridClient::unrestrict` على runtime
    الجسر؛ المفتاح مابيتخزنش.
  - إعادة توليد الربط بـ`flutter_rust_bridge_codegen 2.13.0` (أضافت
    `bridgeDebridUnrestrict` في `api.dart` + تحديث `frb_generated.*`) وبناء
    `target/release/libodm_bridge.so` من جديد (Bionic arm64، 1m00s).
- **Dart**: `lib/data/debrid.dart` (موديل `DebridResult` + أسماء الخدمات)،
  `DownloadsController.start` بقى يقبل `checksum` و`speedLimitBps: 0`،
  ودالة `resolveDebrid`.
- **الترجمة**: 16 مفتاح جديد في `odm_strings.dart` بـ ar/en بنفس التطابق.
- **الاختبارات**: 3 اختبارات widget جديدة (`test/add_download_advanced_test.dart`):
  «بدون حد» + بصمة غير صالحة (رفض) ثم `md5:hex` صالحة (بدّلت الخوارزمية
  ونجحت)، ديبريد ناجح (مرّر الرابط المباشر واسم الملف)، ديبريد فاشل (رسالة
  وبدون بدء). الإجمالي **72 اختبار Flutter ناجح**، `flutter analyze` نظيف،
  `cargo clippy -p odm-bridge --all-targets` نظيف.
- **الإصدار**: `version: 0.0.1+9` (versionName `0.0.1` بيتا، versionCode 9).
- **APK**: `app-release.apk` = 69,779,221 بايت (69.8 MB، 02:30)،
  ونسخة بنفس الـhash في `/sdcard/Download/ODM-0.0.1.apk`
  (SHA-256: `e799d6f6…94ba7942`)، متضمّن `libodm_bridge.so` الجديد
  (بعد strip في `jniLibs/arm64-v8a`).

### المرحلة 10.3 (تحديث 17) — دعم 87 لغة + RTL كامل (2026-12-20)
- **سجل اللغات** `lib/l10n/languages.dart`: 87 لغة (`kOdmLanguages`)، كلها
  مدعومة من `GlobalMaterialLocalizations` في فلاتر (82 لغة في قائمة Flutter
  + 5 متغيرات: `en_GB`, `es_419`, `pt_BR`, `sr_Latn`, `zh_Hant`). الـ`OdmLanguage`
  فيه الكود + الاسم الأصلي + الاسم الإنجليزي + علم RTL، وبيتحوّل لـ`Locale`
  صحيح (السكربت/الدولة). اللغات RTL: ar, fa, he, ps, ug, ur (6 لغات).
- **المترجم**: `OdmStrings` بقى delegate كامل:
  - `ar` و`en` مكتوبين يدويًا في `odm_strings.dart` (نفس التطابق).
  - أي لغة تانية بتُحمَّل من `assets/i18n/<code>.json` (84 ملف، 2.5MB).
  - أي مفتاح ناقص أو ملف ناقص/تالف → يرجع للإنجليزي ثم العربي ثم المفتاح.
  - `en_GB` بيستخدم القاموس الإنجليزي اليدوي.
  - `isSupported` بقى بيقبل الـ87 لغة، و`MaterialApp` في `app.dart`:
    `locale` من `languageByCode` + `supportedLocales` = الـ87، والاتجاه
    (RTL/LTR) جاي من `GlobalWidgetsLocalizations` نفسه.
- **شاشة الاختيار في الإعدادات** (صفحة «عام»): كارت اللغة مكان `_ChoiceCard`
  القديم، بيعرض اسم اللغة الحالية + عدد اللغات، وبيفتح bottom sheet فيه بحث
  بالاسم/الكود + قائمة الـ87 (أيقونة اتجاه RTL/LTR لكل لغة + علامة صح
  للمختارة)، والاختيار بيتحفظ في الإعدادات (`language`).
- **مولّد الترجمات**: `scripts/gen-translations.py` (سكربت جديد):
  - المصدر الوحيد هو القاموس الإنجليزي `_en` في `odm_strings.dart`.
  - يستخدم endpoint المتصفح المجمّع `translate-pa.googleapis.com/v1/translateHtml`
    (HTML escape/unescape + حماية الـ placeholders `{0}` وإلا يرجع للإنجليزي).
  - `--force` لإعادة التوليد، `--only de,fr` لتحديث لغات معينة، `--check`
    للتحقق من تطابق المفاتيح، `--workers N` للتوازي (افتراضي 3).
  - النتيجة: 84 ملف JSON بدون أي batch فاقد، مفاتيح متطابقة 100% مع الـ431
    مفتاح الإنجليزي، وكل الـ placeholders موجودة.
- **الاختبارات الجديدة** (7 اختبارات إضافية):
  - `test/languages_test.dart` (5): عدد الـ87 + دعم Material + عدم التكرار،
    علَم RTL وتحويل الـ`Locale`، تطابق كل ملفات الـJSON مع مفاتيح الإنجليزية
    وعدم وجود قيم فاضية/placeholders ناقصة، تحميل delegate للـ de/en_GB/ar
    والـfallback، واتجاه `MaterialApp` (ar/fa → RTL، de/zh_Hant → LTR).
  - `test/language_picker_test.dart` (2): فتح شيت اللغة من الإعدادات، عرض
    «87 لغة مدعومة»، البحث بـ`deutsch`، رسالة «مفيش لغة بالاسم ده»، اختيار
    `de` بيحفظ `language: 'de'` ويقفل الشيت والكارت يعرض «Deutsch».
  - اتصلحت مشكلة `ListTile` داخل الـ glass surface (كانت بتطبع assertion في
    الاختبارات) بلفّه في `Material(type: MaterialType.transparency)`.
- **النتيجة**: `flutter analyze lib test` نظيف، **79 اختبار Flutter ناجح**.
- **الإصدار**: `version: 0.0.1+10` (versionName `0.0.1` بيتا، versionCode 10).
- **APK**: `app-release.apk` = 70,493,460 بايت (70.5 MB، 03:48)،
  ونسخة بنفس الـhash في `/sdcard/Download/ODM-0.0.1.apk`
  (SHA-256: `664ab33c…be937d`)، متضمّن 84 ملف ترجمة داخل
  `assets/flutter_assets/assets/i18n/` + `libodm_bridge.so` (arm64-v8a).
  التوقيع لسه debug (مفيش `android/key.properties`).

### المرحلة 10.3 (تحديث 18) — سطح المكتب: Linux + Windows + macOS (2026-12-20)
- **مجلدات المنصات**: أُضيفت `linux/` و`windows/` و`macos/` عبر
  `flutter create --platforms=linux,windows,macos` (بدون لمس `android/` أو
  `lib/`). أسماء النوافذ والأحجام الافتراضية اتظبطت: العنوان
  «Our Download Manager»، الحجم 1280×820 — في `windows/runner/main.cpp` +
  `Runner.rc`، `linux/runner/my_application.cc`، و`CFBundleDisplayName` في
  `macos/Runner/Info.plist`.
- **حزمة النافذة**: `window_manager: ^0.5.2` (الإصدار الكلاسيكي plugin).
  ملاحظة مهمة: 0.7.x بيستخدم native-assets hooks (`cnativeapi`) وبيحتاج
  `pkg-config` + `gtk+-3.0` حتى أثناء `flutter test` على الهوست، فرفضناه.
- **`lib/utils/platform.dart`**: `isDesktopPlatform` / `isMacOsPlatform` /
  `isWindowsPlatform` عبر `defaultTargetPlatform` (قابل للاختبار بـ
  `debugDefaultTargetPlatformOverride` وبدون `dart:io`).
- **`lib/desktop/desktop_window.dart`**:
  - `initDesktopWindow()` (تُنادى في `main.dart`): `ensureInitialized` +
    `WindowOptions(size 1280×820, minimumSize 960×620, center, title,
    titleBarStyle: hidden, windowButtonVisibility: false)` + show/focus.
  - `DesktopDragArea` (سحب النافذة من الشريط المخصص) و`DesktopWindow`
    (minimize / toggleMaximize / close) — كلها ملفوفة بـtry/catch
    وno-op على الهاتف/الاختبارات.
- **`lib/desktop/desktop_shell.dart`** — واجهة سطح المكتب:
  - **شريط علوي زجاجي مدمج** (46px) فيه: اسم التطبيق + أزرار سريعة
    (تحميل جديد، تحميل فيديو، تحديث، تبديل الثيم) + أزرار النافذة حسب
    النظام: إشارات macOS الملوّنة يسارًا / أزرار ويندوز-لينكس يمينًا
    (ترتيب فيزيائي ثابت LTR حتى في الواجهة العربية) مع tooltips.
  - **قائمة جانبية** (236px) يسارًا — تنعكس يمينًا تلقائيًا في RTL — فيها
    5 أقسام: التحميلات، الطوابير، السجل، التوصيات، الإعدادات (مع hover
    وتدرّج التمييز للعنصر المختار).
  - **كثافة مريحة** + شاشات الأقسام مدمجة (`embedded: true`) بدون شريط
    رجوع/خلفية مكررة: `DownloadsScreen`, `QueuesScreen`, `HistoryScreen`
    (بتبويب ابتدائي: السجل أو التوصيات), `SettingsScreen`.
  - **اختصارات الكيبورد** (`CallbackShortcuts`):
    `Ctrl/Cmd+N` تحميل جديد، `Ctrl/Cmd+F` تركيز البحث، `Ctrl/Cmd+R` تحديث،
    `Ctrl/Cmd+,` الإعدادات، `Ctrl/Cmd+1..5` تنقّل بين الأقسام.
    وفي قائمة التحميلات (بعد تركيزها): الأسهم للتنقل بين الصفوف مع إطار
    تمييز، `Space` إيقاف/استئناف، `Delete` إلغاء — وبتتجاهل الاختصارات
    أثناء الكتابة في حقل البحث.
  - `app.dart`: `home` = `DesktopShell` على Linux/Windows/macOS و
    `DownloadsScreen` كما هو على الهاتف.
- **الشاشات المدمجة**: `DownloadsScreen` (`embedded`, `searchFocusNode`,
  `listFocusNode`)، `HistoryScreen` (`embedded`, `initialTab`)،
  `QueuesScreen` (`embedded`)، `SettingsScreen` (`embedded`).
- **الترجمات**: 4 مفاتيح جديدة (`nav_recs`, `win_minimize`, `win_maximize`,
  `win_restore`) → 435 مفتاحًا، وزُامنت مع 84 ملف عبر خيار `--sync` الجديد
  في `scripts/gen-translations.py` (يترجم المفاتيح الناقصة فقط ويحتفظ
  بالقديم).
- **التغليف**: `scripts/build-desktop.sh` (بناء المحرك + Flutter + نسخ
  `libodm_bridge.so/.dll/.dylib` داخل الحزمة + أرشيف في `dist/`) و
  `.github/workflows/desktop.yml` (مصفوفة ubuntu/windows/macos-latest تبني
  وترفع الأرشيفات كـ artifacts؛ تشغيل يدوي أو عند push).
- **الاختبارات الجديدة** (5): `test/desktop_shell_test.dart` (4):
  - ظهور الشريط الجانبي وأزرار النافذة والتنقل بين الأقسام الخمسة (سجل،
    توصيات، طوابير، إعدادات، رجوع للتحميلات) + اختفاء FAB الهاتف.
  - اختصارات القائمة: الأسهم للاختيار، Space إيقاف/استئناف، Delete إلغاء.
  - Ctrl+F يركز البحث (والكتابة لا توقف تحميلًا)، Ctrl+R يحدّث، Ctrl+N
    يفتح شيت الإضافة.
  - RTL: القائمة الجانبية تنعكس لليمين وأزرار النافذة تفضل يمينًا.
  - `test/widget_test.dart`: اختبار دخان لتشغيل `OdmApp` (الهاتف).
- **النتيجة**: `flutter analyze lib test` نظيف، **84 اختبار Flutter ناجح**.
- **الإصدار**: `version: 0.0.1+11` (versionName `0.0.1` بيتا، versionCode 11).
- **APK**: `app-release.apk` = 70,504,548 بايت (70.5 MB، 11:35)، ونسخة
  بنفس الـhash في `/sdcard/Download/ODM-0.0.1.apk`
  (SHA-256: `8a97a8a5…16ad9502`)، متضمّن 84 ملف ترجمة +
  `libodm_bridge.so` (arm64-v8a). التوقيع لسه debug.

### المرحلة 10.3 (تحديث 19) — تنقية مشروع أندرويد + تصغير الحجم + أيقونة التطبيق (2026-12-20)
- **حجم APK**: من 70.5 MB إلى 36.1 MB (−48.8%) عبر استبدال حزم الوسائط
  الجاهزة من youtubedl-android بنسخ مخصّصة أخف (arm64-v8a فقط):
  - `libffmpeg.zip.so` = 2,683,929 بايت (FFmpeg 7.1.1 مبني بـ
    `--disable-network` بدون OpenSSL + zlib + lame 3.100 ثابت؛
    SHA-256 `a8001ac9ed94ad5dc6a8b4d92d479c9c8a2fbf00a3f270241c0bcd1b29c01a75`).
  - `libffprobe.so` = 149,984 بايت (`6d98df2c…8446b`)،
    `libffmpeg.so` = 283,176 بايت (`51bd9cea…d7be`).
  - `libpython.zip.so` = 12,170,544 بايت بعد تقليم الحزم غير المستخدمة
    (`scripts/android-media/trim-python.py`، 874 مدخلًا،
    SHA-256 `caf2fa6269edd935faea1dae59451b3887a4e133d4394cc9dd01d740a40b7025`).
  - وصفة إعادة البناء والتحقق في
    `scripts/android-media/{README.md,build-lame.sh,build-ffmpeg.sh,trim-python.py}`؛
    اختُبر FFmpeg محليًا: MP3/M4A/FLAC، دمج mp4، ترجمة SRT/M4A،
    VTT/ASS→SRT، PNG→JPG، وتحميل yt-dlp محلي مع `-x --audio-format mp3`.
- **إعدادات Gradle**: `jniLibs.pickFirsts` لتثبيت ملفات الوسائط الأربعة
  (ملفات التطبيق تغلب نسخ AAR)، إبقاء `isMinifyEnabled=false` و
  `isShrinkResources=false` (R8 كان يكسر youtubedl-android بالانعكاس)،
  تنظيف التعليقات القديمة، وتوثيق `applicationId` الثابت `com.odm.odm_app`.
- **أيقونة التطبيق**: مولّدة عبر `scripts/gen-app-icon.py` (PNG لكل الكثافات
  + أيقونات تكيّفية XML مع background/foreground/monochrome + `roundIcon` +
  `supportsRtl` + خلفيات شاشة البداية الفاتحة/الداكنة و`splash` لـAPI 31+).
- **سكربت البناء**: `scripts/build-apk.sh` محمول (يكتشف جذر المشروع، يدعم
  حاوية proot عبر `ROOTFS` أو البناء المحلي، يكتشف NDK، يبني Rust لـ
  `aarch64-linux-android` عند الحاجة، يفحص وجود ملفات الوسائط الأربعة).
- **تنظيف**: حذف `*.iml` وتحديث `.gitignore` (يتجاهل `libodm_bridge.so` فقط
  داخل jniLibs و`.kotlin/`)، وتحديث `README.md` بخطوات البناء/التوقيع/الحجم/
  الأيقونة/سطح المكتب.
- **الإصدار**: `version: 0.0.1+12` (versionCode 12، الاسم 0.0.1 بيتا).
- **التحقق من APK**: `com.odm.odm_app`، `versionCode=12`، `versionName=0.0.1`،
  `minSdk=24`، `targetSdk=36`، arm64-v8a فقط، 84 ملف ترجمة،
  `libodm_bridge.so` + الوسائط الأربعة المخصّصة، والأيقونة التكيّفية مربوطة
  بـ`application-icon`.
- **APK النهائي**: 36,110,138 بايت (36.1 MB) —
  SHA-256 `b215cdff801536d75d4f55ca720bdd40e23785541039bfa13464f1203af9b569` —
  منسوخ إلى `/sdcard/Download/ODM-0.0.1.apk`.

### المرحلة 10.3 (تحديث 20) — «العلامة العائمة» لسطح المكتب (الخطوة 2) (2026-12-20)
- **الاعتماديات**: استُبدل `window_manager: ^0.5.2` بـ
  `multiview_desktop: ^2.1.0` (محرك Flutter واحد + عزل Dart واحد لكل نوافذ
  النظام عبر FFI، وبدون pkg-config وقت الاختبار).
- **المشغّلات (Runners)**:
  - Linux (`linux/runner/my_application.cc`):
    `multiview_desktop_linux_runner_install` قبل إنشاء النافذة +
    `prepare_dart_project` + `register_primary`، وإزالة `first-frame`
    و`G_APPLICATION_NON_UNIQUE`.
  - Windows (`flutter_window.{h,cpp}` + `main.cpp` + `win32_window.{h,cpp}`):
    `MultiViewDesktopPrepareEngine/CreateMainView/HandleWindowProc`،
    `SetQuitOnClose(false)`، `MultiViewDesktopInitializeShellIntegration`،
    و`CenterOnScreen`.
  - macOS (`MainFlutterWindow.swift` + `AppDelegate.swift`): محرك مشترك +
    `MultiviewDesktopPlugin.prepareEngine` + تفويض دورة الحياة/القائمة.
- **`lib/main.dart`**: على سطح المكتب
  `runMultiApp(home: OdmApp, config: MultiAppConfig(mainWindowOptions:
  1280×820، حد أدنى 960×620، titleBarStyle hidden،
  observers: [FloatingBadgeController.instance]))`، وعلى الهاتف `runApp` كما هو.
- **`lib/desktop/desktop_window.dart`**: أُعيدت كتابته فوق `MultiViewDesktop`
  (`DesktopDragArea` = `DragToMoveArea`، `DesktopWindow.minimize/toggleMaximize/
  close` عبر `MultiViewDesktop.main`) + `syncDesktopShell(themeMode, locale)`
  يدفع تغييرات الثيم/اللغة للنوافذ الثانوية عبر `AppShellPatch` — كله محمي
  بـ`multiViewActive` + try/catch فلا يتأثر الهاتف/الاختبارات.
- **`lib/desktop/floating_badge.dart`** — «العلامة العائمة»:
  - `FloatingBadgeController` (مراقب نوافذ `WindowObserver`): يفتح نافذة
    شفافة بلا إطار `alwaysOnTop` تلقائيًا عند وجود مهمة فيديو
    (جارية/دمج/متوقفة/فاشلة)، ويغلقها عند اكتمال/إلغاء آخر مهمة؛ يختار أحدث
    مهمة غير منتهية؛ يخفيها عن شريط المهام؛ `dismiss()` يخفيها حتى بدء تحميل
    جديد؛ بعد السحب يلتقط حدث `moved`/`move` ويلتصق بأقرب حافة مع هامش 12px
    على شاشة النافذة الحالية (`MultiViewDesktop.screen` + `visibleRect`).
  - `FloatingBadgeView` بثلاث حالات: **حبة** (344×68: أيقونة تحميل متوهجة +
    العنوان + النسبة + شريط `OdmLiquidProgress` + ترس الإعدادات السريعة)،
    **بطاقة** (376×320: الحالة + التقدم + ETA + الجودة + الصيغة + مجلد الحفظ +
    إيقاف/استكمال/فتح المجلد/إلغاء)، **نقطة** (68×68: حلقة تقدم متوهجة)، مع
    مؤقّت خمول 7 ثوانٍ يحوّل الحبة لنقطة أثناء التحميل (قابل للإطفاء)،
    وتبديل تلقائي للحبة/النقطة عند بدء مهمة جديدة.
  - الإعدادات السريعة: التصاق الحواف، التحويل التلقائي لنقطة، التفاصيل،
    إخفاء الآن.
  - الأرقام تحترم إعداد `number_format` عبر `localizeDigits` (النسبة، ETA،
    الجودة).
- **`lib/app.dart`**: بدء `FloatingBadgeController.start(VideoEngine.instance)`
  بعد أول إطار على سطح المكتب، ومزامنة الثيم/اللغة عبر `syncDesktopShell`.
- **الترجمات**: 10 مفاتيح جديدة (`badge_*`) → 445 مفتاحًا، زُومنت مع 84 ملفًا
  عبر `--sync`.
- **الاختبارات الجديدة** (7): `test/floating_badge_test.dart`: اختيار أحدث مهمة
  غير منتهية وتجاهل المنتهية/الملغاة، لا شيء عند عدم وجود مهمة، الحبة ←
  البطاقة (التفاصيل، استكمال/إيقاف، إلغاء واختفاء الحبة)، صيغة الصوت،
  الإعدادات السريعة والتبديلات والإخفاء، البطاقة ← النقطة ← الحبة، الطي.
- **النتيجة**: `flutter analyze lib test` نظيف، **91 اختبار Flutter ناجح**
  (84 + 7)، و`gen-translations.py --check` = 84 ملفًا / 445 مفتاحًا.
- **ملاحظات**: نوافذ سطح المكتب لم تُبنَ محليًا لعدم توفر GTK/Xcode/Visual
  Studio على هوست أندرويد؛ البناء عبر `.github/workflows/desktop.yml` أو أي
  جهاز سطح مكتب (وعلى Wayland قد يتجاهل المجمّع `setPosition`). APK أندرويد
  أُعيد بناؤه من الشجرة النهائية ونجح.

### تحديث 21 — تهيئة Git ورفع المشروع على GitHub (2026-12-20)
- **المستودع**: <https://github.com/Emadhamy/our-download-manager> — **عام**
  (Public)، الفرع الافتراضي `main`، الرخصة GPL-3.0.
- **الالتزام الأول**: `6cd5aef` — 343 ملفًا (~22 MB) تشمل المحرك، تطبيق
  Flutter، مشغّلات سطح المكتب، الاختبارات، سكربتات البناء، وسير عمل CI.
- **الأمان**: `android/key.properties` و`*.jks`/`*.keystore` و`local.properties`
  متجاهلة، والمتتبَّع فقط قالب `key.properties.example` بدون أي أسرار.
- **المتجاهَل**: `target/`، `target-gnu/`، `dist/`، `build/`، `.dart_tool/`،
  `.gradle/`، `testfile.bin`، و`libodm_bridge.so` المولَّد (يبقى تُبنى
  محليًا)، بينما تُتبَّع ملفات الوسائط المخصّصة الأربعة (~15 MB) لأنها مدخلات
  بناء APK.
- **`.gitattributes`**: توحيد نهايات الأسطر (LF) ووسم الصور/الوسائط كثنائيات.
- **CI**: أول push شغّل «Desktop builds» (Linux + Windows + macOS) تلقائيًا؛
  أُضيفت `libx11-dev` لمتطلبات لينكس، وأُضيف شعار حالة البناء إلى `README.md`.
- **نتيجة البناء على GitHub Actions (التشغيل `50642845149`)**:
  - ✅ **Linux**: نجح — `odm-linux` (28.3 MB).
  - ✅ **Windows**: نجح — `odm-windows` (18.0 MB).
  - ✅ **macOS**: نجح — `odm-macos` (26.2 MB).
  - إصلاح لازم من التشغيل الأول (`50641638650`): كان أرشيف ماك يُنتج
    `dist/odm-macos.zip` بينما سير العمل يرفع `dist/odm-macos-*`؛ صار الاسم
    `dist/odm-macos-<arch>.zip` (التزام `3c90327`). وتمت ترقية
    `actions/checkout` و`actions/upload-artifact` إلى `v5` (Node 24).

---

## 4) حالة الاختبارات (حاليًا)

```
cargo test --workspace   →  114 اختبارًا ناجحًا، 0 فشل
cargo clippy --workspace --all-targets  →  0 تحذيرات
cargo check --workspace --all-targets   →  نظيف
dart analyze (frb_smoke) →  No issues found
dart run build_runner    →  dto.freezed.dart مبني بنجاح
smoke.dart (FFI حيّ)     →  32/32 PASS على هذا الجهاز (المرحلتان 5ج+5د)
flutter test (flutter_app) →  91 اختبارًا ناجحًا، 0 فشل
flutter analyze lib test →  No issues found
```

التغطية الرئيسية: النماذج/الإعدادات (core)، التشفير round-trip + رفض كلمة
مرور خاطئة (engine)، التجزئة/الحد/الإعادة/تخطيط الأجزاء (engine)، خادم
HTTP محلي: 32 جزءًا + استكمال + تجزئة ناجحة/فاشلة + منع الاستبدال
(engine/tests)، Debrid ضد خادم وهمي (debrid)، torrent parsing، CLI parsing
+ دورة حياة الطوابير عبر SQLite (cli)، تحويلات DTO (bridge)، ربط Dart
المولَّد يُحلَّل نظيفًا (frb_smoke + flutter_app).

---

## 5) ملاحظات أمان/سلامة مسجلة بطلب المستخدم

1. **التشفير لا يلمس التحميلات العادية أبدًا.** التشفير يحدث فقط عبر أمر
   صريح (`odm encrypt` / `bridge_encrypt_file`). التقسيم متعدد الاتصالات
   "عادي": الأجزاء تُكتب في ملف `.part` واحد ويعيد المحرك تجميعها ثم
   يسميها بالاسم النهائي — لا علاقة للتشفير بهذا المسار، فلا خطر تلف.
2. **كلمة مرور خاطئة تُرفض قبل لمس الملف** (verifier مخزن) — لا إنتاج
   "بيانات عشوائية" صامتة.
3. **التنزيل المكرر لا يستبدل أبدًا**: `file (1).ext`، `file (2).ext`...
   (مطلوب من المستخدم — منفذ ومختبَر).
4. مفتاح التشفير يبقى في الذاكرة فقط (Zeroizing) ولا يُكتب على القرص.

---

## 6) القرارات المسجلة (سجل الموافقات)

1. المنصات: الخمس جميعًا. 2. الواجهة: Flutter. 3. المحرك: Rust فقط.
4. القاعدة: SQLite + جدول recommendations. 5. الترخيص: GPL-3.0-or-later.
6. الشبكة: HTTP/1.1+2+3. 7. بدون متصفح داخلي. 8. المطور: شخص واحد.
9. **لا واجهة قبل الموافقة الصريحة على التصميم.**
10. اتصالات المستخدم: **4 / 8 / 16 / 32** (سلم UI).
11. تخطي ميزة 12 (مشاركة ملفات LAN).
12. الهوية: **ODM** (اسم مستقل عن MDM المرجعي).
13. الطوابير: موعد بدء + إجراء انتهاء (إغلاق الجهاز...) + تشغيل تلقائي.
14. التشفير: خاص بالتطبيق، **وإن وجود خطر تلف ⇒ يُزال التشفير ويبقى
    التقسيم العادي يتجمعه التطبيق** (الوضع الحالي يفي هذا: اختياري + تجميع
    عادي).
15. **تصميم الواجهة «الزجاج السائل» (Liquid Glass 2027) — موافقة نهائية
    2026-12-17** (`design/DESIGN_PROPOSAL.md` + `concept-preview.html`).
16. **«العلامة العائمة» للأنظمة الثلاثة فقط** (ويندوز/لينكس/ماك): حبة
    زجاجية always-on-top فوق الفيديو. **أندرويد: لا حبة عائمة داخل
    التطبيق** — بدلها **نظام المشاركة** في أي متصفح يشغل فيديو.
17. **وعد «لا فقير»**: كل abilities تطبيق MDM المرجعي (84 وثيقة) مغطاة
    في `design/FEATURE_MATRIX.md` — لا يُحذف أي إعداد/ميزة.
18. **الشفافية قوية جدًا عند التنفيذ**: الأسطح **شفافة بوضوح** (الخلفية
    تمر من خلالها) **وبلور شبه معدوم** (sigma ≈ 0–6) — **لا** مظهر
    «زجاج مطحب/فروستي». التفريق بين المستويات بالتعتيم/اللون لا بالـ
    blur (طلب المستخدم صريحًا أثناء بدء التنفيذ 2026-12-17).

---

## 7) الخطوات القادمة (بالترتيب)

### فوري
- [x] ~~تشغيل `flutter_rust_bridge_codegen`~~ — **تم** (المرحلة 5ب).
- [x] ~~التثبت الحيّ من FFI~~ — **تم على هذا الجهاز** (المرحلة 5ج):
      28/28 فحصًا عبر حاوية proot (`scripts/build-gnu.sh`).
- [x] ~~ربط `StreamSink<BridgeEvent>`~~ — **تم** (المرحلة 5د): 60 حدث
      تقدم حيّ + حدث إكمال داخل اختبار smoke.
- [x] ~~بناء `flutter_app` فعليًا~~ — **تم** (المرحلة 6):
      `app-debug.apk` (71.8 MB) مبني ومتحقق منه
      (`com.odm.odm_app` + `native-code: arm64-v8a`).
- [x] ~~تثبيت الـ APK على جهاز حقيقي~~ — **تم** (المرحلة 8): المستخدم
       ثبّت `app-debug.apk` وأكّد أن نظام التصميم يظهر (شفق/زجاج شفاف/
       RTL/شريط سائل). ما تبقّى: مراقبة سجلّات الجسر/المحرك
       (`bridgeInit`) على الجهاز — الـ APK في
       `mobile/flutter_app/build/app/outputs/flutter-apk/`.

### تنفيذ الواجهة (التصميم معتمد — الموافقة نهائية 2026-12-17)
الترتيب المعتمد (من `design/DESIGN_PROPOSAL.md` §11):
- [x] **نظام التصميم** — تم (المرحلة 8): theme كامل (ألوان/زجاج شفاف
      sigma=0/squircle/حركات spring/خطوط) + RTL والعربية من أول يوم.
- [x] **الشاشة الرئيسية** — قائمة تنزيلات حقيقية + بطاقات زجاجية + شريط
      إحصاء + FAB + حالة فارغة + **بحث متسامح + فلاتر حالة بعدّادات** (المرحلة 9.10).
- [x] **إضافة تحميل** — اكتملت (المرحلة 9.1 + تحديث 16): رابط + اسم + presets
      4/8/16/32 + تصنيف + بدء حقيقي + probe (حجم/دعم Range، 9.2) +
      **خيارات متقدمة**: حد السرعة لكل تحميل (افتراضي/بدون حد/256KB..10MB) +
      التحقق من البصمة (SHA-256/SHA-1/MD5/CRC-32 ولصق `algo:hex`) +
      الديبريد (5 خدمات، المفتاح مش بيتحفظ).
- [x] **أزرار السياق على البطاقة** — إيقاف/استئناف (يشمل الفاشل/الملغي)/
      إلغاء/**تحديث الرابط** (9.6) + **إزالة/حذف الملف** (9.7) +
      **فتح الملف/إعادة التسمية** للمكتمل (9.9).
      **باقي**: فتح المجلد.
- [x] **مشاركة أندرويد** — تمت (المرحلة 10.1): ODM هدف مشاركة
      (SEND/SEND_MULTIPLE) + شيت زجاجي للرابط الواحد أو الروابط المتعددة.
- [x] **واجهة سطح المكتب (الخطوة 1)** — تمت (تحديث 18): مجلدات
      `linux/` + `windows/` + `macos/` + `DesktopShell` (شريط علوي زجاجي
      بأزرار نافذة حسب النظام + قائمة جانبية تنعكس في RTL + كثافة مريحة +
      اختصارات كيبورد) + `scripts/build-desktop.sh` +
      `.github/workflows/desktop.yml`.
- [x] **«العلامة العائمة»** — تمت (تحديث 20): حبة زجاجية always-on-top
      عبر `multiview_desktop` (حبة/بطاقة كاملة/نقطة متوهجة + إعدادات سريعة +
      التصاق بالحواف + إخفاء تلقائي)، سطح المكتب فقط.
- [x] **الطوابير + المجدول** — تم (المرحلة 9.12).
- [x] **السجل + التوصيات الذكية** — تم (المرحلة 9.13).
- [x] **الإعدادات (12 صفحة)** — تم (المرحلة 9.14).
- [x] **الخلفيات القابلة للاختيار** — تمت (المرحلة 10.2): شفق/موجة/نجوم/صورتك.
      (الثيمات: داكن/فاتح + 7 ألوان تمييز منفذة في 9.14–9.17).
- [x] **الفيديو** (yt-dlp/ffmpeg) — تمت (المرحلة 10.3): محرك مدمج على
      أندرويد + yt-dlp على سطح المكتب، فحص/جودات/صوت/ترجمة/قوائم تشغيل،
      تقدّم وإلغاء وفتح الملف + «العلامة العائمة» على سطح المكتب (تحديث 20).
- [x] **دعم 87 لغة + RTL** — اكتملت (تحديث 17): سجل 87 لغة + delegate
      للقاموس + 84 ملف ترجمة مولّد (`scripts/gen-translations.py`) + شيت
      اختيار لغة بالبحث في الإعدادات + اتجاه RTL/LTR تلقائي.

### تحسينات محرك مؤجلة
- [ ] التقسيم الديناميكي أثناء التحميل (dynamic segmentation).
- [ ] إيقاف الطوابير في وقت محدد (`--stop-at`) — الجدولة الحالية للبدء فقط.
- [ ] طوابير أعمق: أولويات بين الطوابير، جدولة أسبوعية.

### ميزات باقية من القائمة (1-11)
- [ ] iOS عبر Flutter (بعد الواجهة).
- [ ] تشفير AES-256 **للتحميل نفسه عند تفعيله** (اختياري — بعد استقرار الواجهة).
- [ ] المزامنة السحابية.
- [ ] Usenet/NZB + Metalink.
- [ ] ملحق متصفح (WebExtensions).
- [ ] وضع محمول (USB).
- [ ] التوصيات الذكية: الواجهة (المحرك/القاعدة جاهزان).

---

## 8) أوامر CLI السريعة

```sh
odm download <url> [-c 4|8|16|32] [-l 2M] [--checksum sha256:...] [-o dir]
odm list
odm probe <url>
odm queue create nightly --at 02:30 --on-finish shutdown --startup
odm queue add nightly <download-id>
odm queue run                      # المجدوِل في الخلفية
odm password set                   # كلمة مرور التشفير (مخفية)
odm encrypt secret.pdf --remove
odm decrypt secret.pdf.enc
odm debrid realdebrid <link> --key ...
odm torrent "magnet:?..." -o ~/Downloads
```
