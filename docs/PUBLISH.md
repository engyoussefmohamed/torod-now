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

## 2. السيرفر
```
dotnet publish backend/src/Torod.Api -c Release -o out
```
يشتغل ورا proxy عليه https (زي Caddy أو Nginx). الإعدادات من متغيرات البيئة، ومفيش سر يتكتب في ملف:

```
ASPNETCORE_URLS=http://127.0.0.1:3000
ConnectionStrings__Db=Server=...;User ID=torod;Password=...;Database=torod;SslMode=VerifyFull
App__Secret=<نص عشوائي 32 حرف أو أكتر، ومايتغيرش>
App__UploadDir=/var/lib/torod/uploads
App__WebOrigins__0=https://admin.example.com
App__TrustProxy=true
App__SupportPhone=01xxxxxxxxx
```
- مفاتيح الدفع والرسايل و`App__Live` و`App__PublicUrl`: في [PAYMENTS.md](PAYMENTS.md).
- `SupportPhone`: رقم واتساب الدعم. لو فاضي، زرار "تواصل مع الدعم" مش هيظهر في التطبيق.
- `TrustProxy` يتفعل بس لو السيرفر مش مفتوح للنت غير من الـ proxy.
- يوزر MySQL مايبقاش root. أول تشغيل محتاج صلاحية إنشاء الجداول والـ triggers.
- النسخ الاحتياطي يشمل القاعدة ومجلد الصور. جرب الاسترجاع قبل الإطلاق.
- أول أدمن: `dotnet Torod.Api.dll make-admin <رقم الموبايل>`

## 3. لوحة الإدارة
```
cd admin
flutter build web --dart-define=API_URL=https://api.example.com
```
ارفع `admin/build/web` على دومينها.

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
- المتجر هيطلب روابط `/privacy` و`/delete-account` على دومين السيرفر.

## 5. آيفون
على جهاز Mac: اختار فريق التوقيع في Xcode، وبعدها `flutter build ipa` بنفس الإعدادات. النسخة دي لسه ماتجربتش.

## 6. بعد التشغيل
- راقب `/health`.
- بص على المطابقة اليومية في صفحة الحسابات كل يوم، واشحن حساب السحب قبل ما يخلص.
- ابدأ بمدينة واحدة وحدود صغيرة لتمن البضاعة.
