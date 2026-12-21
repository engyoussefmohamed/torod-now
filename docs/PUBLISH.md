# نشر Torod Now

## 1. المطلوب قبل النشر
السيرفر بيرفض يشتغل في وضع الإنتاج لحد ما أول بندين يتنفذوا.

| المطلوب | ليه | مكانه في الكود |
|---|---|---|
| شركة دفع مرخصة، ورد مكتوب منها ومن محامي على حجز الفلوس | الحجز نشاط منظم من البنك المركزي | [PAYMENTS.md](PAYMENTS.md) |
| حساب SMS Misr | كود الدخول والسحب | [PAYMENTS.md](PAYMENTS.md) |
| دومين واستضافة وقاعدة MySQL 8 عليها نسخ احتياطي | السيرفر | `App` و`ConnectionStrings` |
| مزود خرائط بحساب | خرائط OpenStreetMap العامة مش للاستخدام التجاري | `TILE_URL` |
| حساب Google Play، وحساب Apple وجهاز Mac للآيفون | المتاجر | |
| مراجعة محامي لصفحات الخصوصية والشروط، وبيانات الشركة | المتاجر بتطلبها | `Account.cs` |
| رقم واتساب للدعم | الناس تلاقي حد يرد عليها | `App__SupportPhone` |
| ملف اللوجو الأصلي | الحالي مؤقت | `core/lib/src/brand.dart` |

## 2. السيرفر ولوحة الإدارة
الملفات في `deploy/`، لسيرفر **Ubuntu 24.04 جديد وفاضي**. التركيب نفسه ماتجربش على سيرفر حقيقي، فجربه قبل يوم الإطلاق. النسخ الاحتياطي والاسترجاع متجربين على جهاز التطوير.

**قبل ما تبدأ:** وجّه دومينين (زي `api.example.com` و`admin.example.com`) على عنوان السيرفر.

**1. على جهازك**، ابني النسخة وارفعها:
```
powershell deploy/build.ps1 -Api https://api.example.com -Tiles "<رابط مزود الخرائط>"
scp deploy/out/torod.tar.gz root@<السيرفر>:
```
**2. على السيرفر**، مرة واحدة بس:
```
mkdir -p release && tar -xzf torod.tar.gz -C release && cd release
bash files/install.sh api.example.com admin.example.com
nano /etc/torod/torod.env
bash files/update.sh
```
`install.sh` بيركب MySQL وCaddy (بيجيب https لوحده)، ويعمل الباسوردات والسر العشوائي، ويقفل البورتات. المفاتيح تتكتب في `/etc/torod/torod.env`، وشرحها في [PAYMENTS.md](PAYMENTS.md). **`App__Secret` مايتغيرش بعد التشغيل.**

**3. أول أدمن:**
```
systemd-run --pipe --wait -p User=torod -p EnvironmentFile=/etc/torod/torod.env -p WorkingDirectory=/var/lib/torod \
  /opt/torod/current/api/Torod.Api make-admin <رقم الموبايل>
```
**كل نسخة جديدة:** ابني وارفع وفك في مجلد جديد، وشغّل `bash files/update.sh`. بياخد نسخة احتياطية الأول، ولو النسخة الجديدة مابتردش بيرجّع القديمة.

لو حاجة وقفت: `journalctl -u torod -n 50`.

- `App__SupportPhone`: رقم واتساب الدعم. لو فاضي، زرار "تواصل مع الدعم" مش هيظهر.
- `App__TrustProxy=true` صح طول ما السيرفر ورا Caddy بس، زي ما التركيب بيعمل.

## 3. النسخ الاحتياطي
- كل يوم 1:30 بالليل (UTC) في `/var/backups/torod`: القاعدة والصور، وبيفضل آخر 14.
- **لازم نسخة بره السيرفر كمان**، عشان لو السيرفر نفسه ضاع. ركب `rclone`، واعمل مكان مشفر (`crypt`) لأن الصور فيها بطاقات، وحط `BACKUP_REMOTE=<المكان>:torod` في `/etc/torod/backup.env`.
- اتأكد إنه شغال: `systemctl status torod-backup` و`ls /var/backups/torod`.
- **بروفة استرجاع قبل الإطلاق، وكل شهر.** بتتحط في قاعدة لوحدها ومابتلمسش الحقيقية:
```
mysql -e "GRANT ALL ON torod_check.* TO 'torod'@'localhost'"
bash /opt/torod/current/files/restore.sh /var/backups/torod/<المجلد> torod_check /tmp/torod-check
mysql -e "DROP DATABASE torod_check"; rm -rf /tmp/torod-check
```
بتقول عدد المستخدمين والشحنات، وإن حسابات الفلوس مظبوطة، ومفيش صور ناقصة.

## 4. أندرويد
مفتاح التوقيع بيتعمل مرة واحدة. **احفظ نسخة منه ومن الباسورد في مكان آمن.**
```
keytool -genkeypair -v -keystore torod-upload.jks -alias upload -keyalg RSA -keysize 4096 -validity 10000
```
`keytool` موجود في مجلد `jbr/bin` جوه Android Studio. اعمل `app/android/key.properties` (مش بيترفع على Git):
```
storeFile=C:/path/outside/the/project/torod-upload.jks
storePassword=...
keyAlias=upload
keyPassword=...
```
وبعدها:
```
cd app
flutter build appbundle --dart-define=API_URL=https://api.example.com --dart-define=TILE_URL=https://...
```
الملف: `app/build/app/outputs/bundle/release/app-release.aab`. من غير المفتاح بيطلع مش موقّع والمتجر بيرفضه.

- اسم التطبيق `com.torodnow.app` **مايتغيرش بعد أول نشر**.
- زود رقم `version` في `app/pubspec.yaml` مع كل نسخة.
- **تتبع الناقل في الخلفية:** Google Play هيطلب في صفحة App content توضيح لاستخدام `FOREGROUND_SERVICE_LOCATION`، وفيديو قصير. الوصف: "الناقل بيدوس (أنا في الطريق)، فمكانه يظهر للبايع والمشتري بإشعار ثابت، ويقف لوحده لما الشحنة تخلص". صوّر الخطوات دي.
- المتجر هيطلب روابط `/privacy` و`/delete-account` على دومين السيرفر.

## 5. آيفون
على جهاز Mac: اختار فريق التوقيع في Xcode، وبعدها `flutter build ipa` بنفس الإعدادات. النسخة دي لسه ماتجربتش، ومنها تتبع الناقل في الخلفية.

## 6. بعد التشغيل
- راقب `/health`.
- بص على المطابقة اليومية في صفحة الحسابات كل يوم، واشحن حساب السحب قبل ما يخلص.
- ابدأ بمدينة واحدة وحدود صغيرة لتمن البضاعة.
