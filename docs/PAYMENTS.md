# تفعيل الـ SMS والدفع الحقيقي

الكود جاهز ومتجرب على ردود مقلدة من توثيق الشركات. **لسه ماتجربش مع Paymob ولا SMS Misr نفسهم**، لأن ده محتاج مفاتيحك.

**المفاتيح ماتتبعتش لحد ولا تتكتب في ملف جوه المشروع.** الأوامر اللي تحت بتحفظها بره المشروع على جهازك.

## 1. المطلوب منك

### من Paymob (حساب التاجر)
من لوحة التحكم، وضع **Test**:
- Secret Key وPublic Key وAPI Key وHMAC Secret.
- Integration ID للكارت، وواحد للمحافظ. **بلاش الكشك (فوري/أمان)**: Paymob مابترجعش فلوسه.

### من Paymob Payouts (حساب منفصل للسحب)
- رابط بيئة التجربة، وClient ID وClient Secret وUsername وPassword.

### من SMS Misr
- Username وPassword.
- رمز (token) اسم المرسل، ورمز قالب الـ OTP المتوافق عليه.
- توثيقهم الرسمي مافتحش وقت كتابة الربط، فالربط معمول من مكتبات منشورة. قارن الحقول باللي في لوحة حسابك قبل أول رسالة.

### رد مكتوب من Paymob ومن محامي، قبل أول جنيه حقيقي
1. مسموح نستقبل تمن بضاعة لحساب بايع تاني ونحوله بعد التسليم؟ أقصى مدة كام؟ ولا محتاجين ترخيص أو ميزة Split؟
2. الفلوس بتنزل حسابنا البنكي إمتى؟ حساب السحب بيتشحن لوحده، فمحتاجين سيولة مقدمة.
3. رسوم كل طريقة دفع وتحويل كام؟ وبترجع مع الـ refund؟
4. مسموح بند "رسوم خدمة" على المشتري؟
5. الرقم القومي للمستلم إلزامي في التحويل؟ التطبيق دلوقتي مش بيطلبه.

## 2. التجربة على جهازك
افتح PowerShell في مجلد المشروع. غيّر اللي بين `< >`، وشغّل الجزء اللي مفاتيحه معاك بس. كل خدمة بتتفعل لوحدها.

```powershell
$p = 'backend/src/Torod.Api'

# الدفع والسحب
dotnet user-secrets set App:Paymob:SecretKey "<egy_sk_test_...>" --project $p
dotnet user-secrets set App:Paymob:PublicKey "<egy_pk_test_...>" --project $p
dotnet user-secrets set App:Paymob:ApiKey "<...>" --project $p
dotnet user-secrets set App:Paymob:HmacSecret "<...>" --project $p
dotnet user-secrets set App:Paymob:Integrations:0 "<رقم الكارت>" --project $p
dotnet user-secrets set App:Paymob:Integrations:1 "<رقم المحافظ>" --project $p
dotnet user-secrets set App:Paymob:BillingEmail "<ايميل الشركة>" --project $p
dotnet user-secrets set App:Paymob:PayoutsUrl "<https://...>" --project $p
dotnet user-secrets set App:Paymob:PayoutsClientId "<...>" --project $p
dotnet user-secrets set App:Paymob:PayoutsClientSecret "<...>" --project $p
dotnet user-secrets set App:Paymob:PayoutsUsername "<...>" --project $p
dotnet user-secrets set App:Paymob:PayoutsPassword "<...>" --project $p
dotnet user-secrets set App:Payments paymob --project $p

# الرسايل
dotnet user-secrets set App:SmsMisr:Username "<...>" --project $p
dotnet user-secrets set App:SmsMisr:Password "<...>" --project $p
dotnet user-secrets set App:SmsMisr:Sender "<...>" --project $p
dotnet user-secrets set App:SmsMisr:Template "<...>" --project $p
dotnet user-secrets set App:Sms smsmisr --project $p
```

وبعدها `start.cmd` زي العادي. لو مفتاح ناقص السيرفر هيقولك اسمه وماهيقومش.

- لوقف خدمة والرجوع للتجريبي: `dotnet user-secrets set App:Payments fake --project $p`، ومثلها `App:Sms`.
- على جهازك إشعار Paymob مش هيوصل، والسيرفر بيسأل بنفسه. استنى لحد نص دقيقة بعد الدفع.
- بيئة التجربة عند SMS Misr ممكن ماتوصّلش رسالة فعلًا للموبايل. ابدأ بالدفع وسيب الرسايل على `fake`.

### اللي لازم يتجرب ويعدي
- [ ] دفع بالكارت، والشحنة تبقى "الفلوس محجوزة".
- [ ] كارت مرفوض، وبعده دفع ناجح لنفس الشحنة.
- [ ] إلغاء بعد الدفع، والفلوس ترجع كاملة أو من غير رسوم الخدمة حسب مين لغى.
- [ ] إلغاء بعد تحرك الناقل: إرجاع جزئي.
- [ ] إلغاء بعد ما ميعاد الناقل عدى وهو ماتحركش: المبلغ يرجع ومعاه رسوم الخدمة.
- [ ] مستخدم عليه فلوس يسددها من المحفظة، والرصيد يبقى صفر.
- [ ] سحب على محفظة، وسحب على حساب بنكي.
- [ ] سحب لرقم غلط، والمبلغ يرجع للرصيد.
- [ ] صفحة الحسابات: رصيد حساب السحب ظاهر، ومطابقة اليوم اللي بعده من غير فروق.

## 3. التشغيل الحقيقي
بعد الردود المكتوبة، وسيرفر عليه https. على السيرفر المفاتيح في متغيرات البيئة، بنفس الأسماء و`__` مكان `:`

```
App__Live=true
App__PublicUrl=https://api.example.com
App__Payments=paymob
App__Paymob__SecretKey=<المفتاح الحقيقي>
...
App__Sms=smsmisr
App__AllowedPhones__0=01xxxxxxxxx
```

- السيرفر بيرفض يقوم لو `Live` شغال بمفتاح تجريبي، أو العكس.
- ابدأ بـ `AllowedPhones`: الأرقام دي بس تقدر تدخل. ادفع واسحب ورجّع مبالغ صغيرة، وقارنها بكشف Paymob والبنك. بعدها شيل السطر وافتح للناس.
- حدد رسوم الخدمة من إعدادات لوحة الإدارة. **دلوقتي صفر**، يعني رسوم Paymob هتبقى عليك لحد ما تحطها.
- لو حصلت مشكلة: "استقبال الدفع" و"سحب الأرصدة" في نفس الصفحة بيوقفوا فورًا. الإرجاع للمشترين مابيقفش.

## 4. لما تحصل مشكلة
كله في صفحة الحسابات:
- **تحويل "بيتحول" من فترة:** السبب مكتوب تحته. السيرفر بيسأل عنه كل 5 دقايق، ومابيبعتوش تاني قبل ما يتأكد إنه ماوصلش.
- **إرجاع "مانجحش":** حل السبب (غالبًا رصيد Paymob مش كفاية)، ودوس "حوّل تاني".
- **فرق في المطابقة اليومية:** راجع الرقم المكتوب في لوحة Paymob.
- **"charged twice" في سجل السيرفر:** حد دفع مرتين على نفس الصفحة. رجّع التانية من لوحة Paymob بإيدك.
