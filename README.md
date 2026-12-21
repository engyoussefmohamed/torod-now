# Torod Now

سوق نقل شحنات بالتفاوض مع دفع مضمون.

- `backend/`: السيرفر (ASP.NET Core 10 + MySQL 8)
- `app/`: تطبيق الموبايل (Flutter)
- `admin/`: لوحة الإدارة (Flutter Web)
- `core/`: المشترك بين التطبيقين
- `e2e/`: اختبار آلي على الشاشات
- `docs/PUBLISH.md`: خطوات النشر
- `docs/PAYMENTS.md`: تفعيل الـ SMS والدفع الحقيقي

## التجربة على الجهاز
دوس مرتين على `start.cmd`. بيشغل القاعدة والسيرفر ويفتح أربع صفحات:

| الصفحة | الدور |
|---|---|
| http://localhost:5001 | بايع |
| http://localhost:5003 | مشتري |
| http://localhost:5004 | ناقل |
| http://localhost:5002 | الإدارة، برقم `01000000009` |

كل صفحة ليها دخول لوحدها. استخدم أي رقم موبايل مصري، والكود بيظهر على الشاشة.

## للمطورين
```
powershell backend/db.ps1          # MySQL خاص بالمشروع على 3307، مالوش علاقة بالموجود على 3306
powershell backend/db.ps1 stop
cd backend
dotnet run --project src/Torod.Api # http://localhost:3000
dotnet test                        # على قاعدة منفصلة اسمها torod_test
dotnet run --project src/Torod.Api -- make-admin 01012345678
```
لو MySQL مش في المكان المعتاد، حط مسار مجلد `bin` في `MYSQL_BIN`. البيانات في `%LOCALAPPDATA%\torod-now-devdb`.

اختبار الشاشات، من مجلد `e2e`. بيستخدم بورتات وقاعدة لوحده، فيشتغل جنب `start.cmd`:
```
npm install
powershell ./build.ps1
node run.mjs
```

## قواعد ماتتكسرش
- الفلوس قروش صحيحة، وكل حركة في `ledger_*` مجموعها صفر. القاعدة نفسها بترفض التعديل والمسح.
- أي تغيير في شحنة يبدأ بـ `ShipmentService.Lock`، والحالة والفلوس في نفس الـ transaction.
- قواعد التقسيم في `Money.cs`، والانتقالات المسموحة في `Shipment.cs`.
- الأكواد مابتوصلش للناقل في أي رد.
- `schema.sql` بينشئ الجداول الناقصة بس. أي تعديل على جدول موجود يتضاف في آخر `Migrations.cs`، واللي اتنفذ مايتعدلش.
- أي حاجة بتصرف من رصيد تقفل صف المستخدم الأول (`LockWallet`).
- أي رد مش مؤكد من شركة الدفع يبقى "مستني"، ويتسأل عنه قبل ما يتبعت تاني.

## قبل التشغيل الحقيقي
- الربط مع Paymob وSMS Misr مكتوب، ولسه ماتجربش بمفاتيح حقيقية. الخطوات في `docs/PAYMENTS.md`.
- الأرقام في `Settings.cs` مبدئية، والأدمن يغيرها من اللوحة.
