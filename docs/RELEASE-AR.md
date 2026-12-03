# خطوة بخطوة من ويندوز إلى TestFlight

## أول خطوة من حسابك

1. افتح [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list). إذا ما سجلت التطبيق بعد، سجّل **App ID** من نوع App بمعرّف صريح `com.physiquetrack.app`.
2. افتح [App Store Connect → Apps](https://appstoreconnect.apple.com/apps) وسوِّ **New App**. اختَر iOS، الاسم PhysiqueTrack إذا متاح، الإنكليزية لغة رئيسية، ومعرّف التطبيق نفسه. استخدم مثلاً `physiquetrack-ios` كـ SKU إذا كان جديداً. إذا التطبيق موجود بمعرّف مختلف، لا تنشئ سجلاً ثانياً قبل مطابقة المعرّف.
3. إذا طلب الحساب إكمال اتفاقية أو مصادقة، سوِّها بحسابك. يكفي أن تخبرني إن سجل التطبيق ظهر والمعرّف المستخدم. لا ترسل رمز دخول أو مفتاح.

## تجهيز شهادة التوزيع من ويندوز

نحتاج شهادة **Apple Distribution** ومفتاحها الخاص، وملف توزيع **App Store Connect** للمعرّف أعلاه. تقدر تنشئ طلب الشهادة **CSR** من ويندوز باستخدام OpenSSL، وترفع الـCSR إلى Apple. بعدها تجمع الشهادة التي تنزّلها مع مفتاحك الأصلي بملف `.p12`. أنشئ ملف `.mobileprovision` من [بوابة Apple](https://developer.apple.com/help/account/provisioning-profiles/create-an-app-store-provisioning-profile) مع اختيار App ID وشهادة التوزيع المطابقين. احفظ المفتاح الخاص في مكان آمن؛ الشهادة وحدها ما تكفي للتوقيع.

من [Users and Access → Integrations](https://appstoreconnect.apple.com/access/integrations/api)، فعّل وصول API إذا طلبته Apple، وأنشئ مفتاح فريق للرفع بدور **Developer** مبدئياً. احتفظ بملف `.p8` وKey ID وIssuer ID. مفاتيح الفريق في Apple لها وصول لجميع التطبيقات حسب الدور الممنوح.

في GitHub افتح **Settings → Environments** وأنشئ بيئة `app-store` وحصّرها على `main`. أضف Variable باسم `APPLE_TEAM_ID`. في قسم **Environment secrets** أضف:

| الاسم | القيمة |
| --- | --- |
| `DISTRIBUTION_P12_BASE64` | ملف `.p12` محوّل إلى Base64 |
| `DISTRIBUTION_P12_PASSWORD` | كلمة مرور ملف `.p12` |
| `APP_STORE_PROFILE_BASE64` | ملف `.mobileprovision` محوّل إلى Base64 |
| `ASC_KEY_ID` | Key ID من Apple |
| `ASC_ISSUER_ID` | Issuer ID من Apple |
| `ASC_PRIVATE_KEY` | كامل محتوى `.p8` بما فيه البداية والنهاية |

على ويندوز تقدر تنسخ Base64 للحافظة بدون طباعته باستعمال PowerShell:

```powershell
Set-Clipboard -Value ([Convert]::ToBase64String([IO.File]::ReadAllBytes((Resolve-Path 'C:\path\file.p12').Path)))
```

بعد دمج التغييرات في `main`، شغّل **Upload signed iOS build to App Store Connect** برقم بناء جديد. بعد معالجة Apple للبناء، افتح **TestFlight → Internal Testing** وأضفه لمجموعة الاختبار. مسار البناء يرفع الملف إلى App Store Connect، حيث تتولى أنت تقديمه للمراجعة عندما تكون جاهزاً.

## شراء Pro

- النوع **Non-Consumable**، الاسم **PhysiqueTrack Pro**، المعرّف `com.physiquetrack.app.pro.lifetime`.
- السعر المقترح كبداية **4.99 دولار** في متجر الولايات المتحدة فقط بسعره المقابل الذي توفره Apple. شاشة الشراء تجيب السعر الفعلي من App Store حسب بلد المشتري. ماكو اشتراك أو فترة تجريبية.
- فعّل اتفاقية التطبيقات المدفوعة وأكمل قسم الضرائب والبنك من حسابك. تأكد أن Apple تدعم تفاصيل بنك الاستلام الفعلية التي أعطاك إياها Payoneer.
- أنشئ المنتج من **Monetization → In-App Purchases**، وأضف ترجمة الاسم والوصف بالعربي والإنكليزي. اختبر الشراء والاستعادة عبر Sandbox/TestFlight، ثم أرفق أول شراء مع نسخة التطبيق عند تقديمها للمراجعة. [تعليمات Apple](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-in-app-purchase/)

## قبل تقديم التطبيق للمراجعة

- جرّب اللغتين، Ghost Camera، القفل وإخفاء المعاينة عند مغادرة التطبيق، والمقارنة. اختبر فيديو من صورتين وعدة صور للتأكد من الترتيب والمدة وجودة الطمس. افحص الفيديو يدوياً قبل مشاركته؛ كشف الوجه تلقائي وقد يفوّت وجوهاً.
- جهّز رابط خصوصية عام HTTPS من [نص السياسة](PRIVACY.md) ورابط دعم فيه وسيلة تواصل فعلية، وأضف الرابطين إلى App Store Connect. راجع إفصاح الخصوصية بحسب الإصدار الذي سترفعه. التطبيق يخزّن البيانات محلياً ويستخدم StoreKit للشراء. سياسة داخل التطبيق موجودة.
- اختر لقطات شاشة من آيفون ببيانات مثال، واستخدم Ghost Camera والمقارنة والخصوصية كمشاهد أساسية، من غير نشر صور شخص حقيقي بلا إذنه.
- جهّز عمر التطبيق ومعلومات المراجعة وحالة التشفير حسب النسخة الموقّعة. اختر الإصدار اليدوي في App Store إذا تريد تراجع الموعد بعد الموافقة.
