# ส่งแอปขึ้น Google Play · App Store · Huawei AppGallery

แอปชุดเดียว บิลด์ได้ 2 แบบ:

| บิลด์ | ใช้กับ | Push | แผนที่ | เข้าสู่ระบบ |
|---|---|---|---|---|
| `NX_STORE=google` (ค่าเริ่มต้น) | Google Play, App Store | FCM | Google Maps (ถ้ามีคีย์) ไม่มีคีย์ใช้ OpenStreetMap | อีเมล/รหัสผ่าน, OTP, LINE, Google, Apple (เฉพาะ iOS) |
| `NX_STORE=huawei` | AppGallery | HMS Push Kit (ไม่มี HMS ใช้ FCM) | OpenStreetMap | อีเมล/รหัสผ่าน, OTP, LINE, Google (ใช้ได้ถ้ามี GBox / microG) |

ไม่รวม HarmonyOS NEXT (5 ขึ้นไป) ซึ่งไม่รันแอป Android

## 1. Secret ที่ต้องใส่ใน GitHub

Settings → Secrets and variables → Actions ทุกตัวไม่บังคับ: ไม่ใส่ CI ก็ยังบิลด์ผ่าน แค่ฟีเจอร์นั้นปิด

| Secret | ค่า | ใช้ทำอะไร |
|---|---|---|
| `ANDROID_TESTER_KEYSTORE_BASE64`, `ANDROID_TESTER_KEYSTORE_PASSWORD` | กุญแจทดสอบ (ดู `GOOGLE_SIGNIN.md`) | APK ทดสอบ SHA-1 คงที่ |
| `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` | กุญแจ upload ของ Play / AppGallery | AAB สำหรับส่ง store |
| `GOOGLE_SERVICES_JSON_BASE64` | `base64 -w0 google-services.json` (Firebase → Android app) | Push Android |
| `GOOGLE_SERVICE_INFO_PLIST_BASE64` | `base64 -w0 GoogleService-Info.plist` (Firebase → iOS app) | Push iPhone |
| `MAPS_API_KEY` | Google Maps SDK key (Android + iOS) | Google Maps |
| `IOS_GOOGLE_CLIENT_ID` | iOS OAuth client id `xxxx.apps.googleusercontent.com` | ปุ่ม Google บน iPhone |
| `IOS_DIST_CERT_P12_BASE64`, `IOS_DIST_CERT_PASSWORD` | ใบรับรอง Apple Distribution (.p12) | เซ็น .ipa |
| `IOS_PROFILE_BASE64` | App Store provisioning profile ของ `com.moai.nextt.mobile` | เซ็น .ipa |
| `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64` | App Store Connect API key | ส่ง TestFlight (เฉพาะ branch `main`) |
| `AGCONNECT_SERVICES_JSON_BASE64` | `base64 -w0 agconnect-services.json` (AppGallery Connect) | Push Huawei |

ไฟล์ที่ CI สร้างจาก secret อยู่ใน `.gitignore` ทั้งหมด ห้าม commit:
`google-services.json`, `GoogleService-Info.plist`, `ios/Flutter/Secrets.xcconfig`,
`agconnect-services.json`, `*.keystore`, `key.properties`

### ผลจาก CI (Actions → run → Artifacts)

- `app-release-arm64-apk` — APK ทดสอบ (Google)
- `app-release-aab-play` — ส่ง Google Play (เมื่อมีกุญแจ release)
- `app-huawei-appgallery` — APK arm64 และ AAB สำหรับ AppGallery
- `app-ios-ipa` — .ipa (เมื่อมี secret เซ็น iOS ครบ)

**เลข build:** AAB (Play / Huawei) และ iOS ใช้ **เลข run ของ workflow** เป็น versionCode / build number
(ดูได้ใน Summary ของ run) ไม่ใช้เลขหลัง `+` ใน pubspec — จึงไม่ซ้ำกับที่ขึ้น store แล้ว
ใส่ `android_build` ตอน Run workflow เพื่อกำหนดเลขเองได้ ·
ถ้าบิลด์ AAB ที่เครื่อง ต้องใส่ `--build-number` สูงกว่าตัวล่าสุดใน Play (ดู App bundle explorer)

## 2. ค่าที่ต้องตั้งบนเซิร์ฟเวอร์ NEXTX (env)

เป็น endpoint เพิ่มใหม่ทั้งหมด ไม่กระทบเว็บเดิม

| env | ใช้กับ |
|---|---|
| `SUPPORT_EMAIL` | อีเมลติดต่อบนหน้า `/account-deletion` |
| `ANDROID_APP_SHA256` | SHA-256 ของกุญแจเซ็น (Play App Signing, AppGallery, ทดสอบ) คั่นด้วยคอมมา → `/.well-known/assetlinks.json` |
| `IOS_TEAM_ID` | Team ID ของ Apple → `/.well-known/apple-app-site-association` |
| `APPLE_CLIENT_IDS` | bundle id ที่รับ Sign in with Apple (ค่าเริ่มต้น `com.moai.nextt.mobile`) |
| `HMS_APP_ID`, `HMS_CLIENT_ID`, `HMS_CLIENT_SECRET` | ส่ง Push ผ่าน Huawei |
| FCM (`FCM_SERVICE_ACCOUNT_JSON` ฯลฯ) | ใช้ของเดิม |

ถ้าเว็บ `moainext.moai-crm.com` ไม่ได้ส่ง `/.well-known/*` และ `/account-deletion` ต่อไปที่ backend
ให้ตั้ง reverse proxy ส่งต่อ 3 path นี้ หรือวางไฟล์ JSON ที่ได้จาก backend ไว้บน web host

## 3. Google Play

1. Play Console → สร้างแอป `com.moai.nextt.mobile`
2. เปิด **Play App Signing** แล้วอัปโหลด AAB จาก artifact `app-release-aab-play`
3. App integrity → คัดลอก SHA-1 และ SHA-256 ของ **App signing key**
   - SHA-1 → Google Cloud: สร้าง Android OAuth client เพิ่ม (ดู `GOOGLE_SIGNIN.md`)
   - SHA-256 → env `ANDROID_APP_SHA256` ของเซิร์ฟเวอร์ (App Links)
4. App content:
   - **Data safety**: เก็บ ชื่อ อีเมล เบอร์โทร ตำแหน่งที่แม่นยำ รูปภาพ **เสียง (Audio → Voice or sound recordings)**
     **ข้อความในแอป (บทถอดเสียงสาย / สรุป)** ข้อมูลระบุตัวตน ข้อมูลแอป crash log
     เพื่อการทำงานของแอปเท่านั้น ไม่ขาย ไม่แชร์เพื่อโฆษณา เข้ารหัสระหว่างส่ง ผู้ใช้ขอลบได้
     - เสียงและบทถอดเสียงในสาย (ISAAC AI การสื่อสาร): เก็บเมื่อผู้ใช้ยินยอมในสายเท่านั้น, ส่งให้ผู้ให้บริการ AI
       (OpenAI) เพื่อถอดเสียง/สรุป, เก็บตามระยะที่ผู้ดูแลธุรกิจตั้ง แล้วลบอัตโนมัติ, ผู้ใช้ลบของตัวเองได้
     - เสียงประชุมที่อัดใน ISAAC Notebook: อัดเมื่อผู้ใช้กดอัดเองเท่านั้น, ถอดเสียง/สรุปด้วย OpenAI,
       เก็บตามระยะเดียวกับ AI การสื่อสาร (ดูข้อ 7.4), ลบได้ทีละรายการ / ทั้งเล่ม / "ลบข้อมูลของฉัน"
   - **Foreground service permissions**: ประกาศ `microphone` (อัดเสียงประชุม) — ข้อความและวิดีโออยู่ในข้อ 7.1
   - **Account deletion**: ใส่ลิงก์ `https://<เซิร์ฟเวอร์>/account-deletion` และบอกว่าลบในแอปได้ที่ โปรไฟล์ → บัญชีและความปลอดภัย → ลบบัญชี
   - **Location permission**: ใช้ขณะใช้งานแอปเท่านั้น (เช็คอิน ลงเวลา)
   - Privacy policy URL
5. ภาพหน้าจอ: มือถือ 1080×1920 ขึ้นไป, แท็บเล็ต 7" และ 10", มือถือจอพับ (แนะนำ)
6. ข้อความหน้าร้าน (ชื่อ / คำอธิบายสั้น / คำอธิบายเต็ม / การตั้งค่า Store): ดู `PLAY_STORE_LISTING.md`
7. หน้า **Store listing** และ **Store settings** ต้องใช้สิทธิ์ "จัดการการแสดงข้อมูลสินค้าใน Store"
   — ถ้าบัญชีที่ใช้ไม่ใช่เจ้าของ ให้เจ้าของเพิ่มสิทธิ์ใน ผู้ใช้และสิทธิ์ ก่อน

**ค่าที่ได้แล้ว (30 พ.ย. 2569)**

| รายการ | ค่า |
|---|---|
| App signing key (Google) SHA-256 | `4A:FF:DB:CF:55:5B:37:77:B9:25:94:48:9A:AE:21:02:60:22:C1:C3:31:09:49:3D:62:2D:2C:21:67:83:9F:24` |
| Upload key SHA-1 | `B7:D2:43:40:80:98:2E:33:A9:C4:36:19:1F:B7:AA:2D:F4:6E:F3:A9` |
| Internal testing opt-in | `https://play.google.com/apps/internaltest/4700790774694539257` |

- SHA-256 ข้างบนต้องไปอยู่ใน env `ANDROID_APP_SHA256` ของเซิร์ฟเวอร์ (ตอนนี้ `assetlinks.json` ยังเป็นค่าตัวอย่าง)
- SHA-1 ของ **App signing key** (ไม่ใช่ upload key) ใช้สร้าง Android OAuth client — คัดลอกจาก App integrity → การลงนามแอป
- ไฟล์ upload keystore และรหัสผ่านเก็บนอก git — ห้ามทำหาย (ถ้าหายต้องขอรีเซ็ต upload key กับ Google)
- ตั้ง secret จาก Windows PowerShell ให้ใช้ `gh secret set NAME --body "<value>"` — ถ้า pipe ค่าเข้า stdin
  PowerShell 5.1 จะเติม CRLF ท้ายค่า ทำให้ `keytool` เปิด keystore ไม่ได้ใน CI

## 4. App Store (iPhone / iPad)

1. Apple Developer → Identifiers → `com.moai.nextt.mobile` เปิด capability:
   Push Notifications, Sign in with Apple, Associated Domains
2. Certificates: Apple Distribution (.p12) และ Profile แบบ App Store → ใส่ secret
3. Keys:
   - APNs key (.p8) → อัปโหลดใน Firebase → Project settings → Cloud Messaging → Apple app
   - App Store Connect API key → secret `ASC_*`
4. Google Cloud → สร้าง OAuth client ชนิด **iOS** (bundle id `com.moai.nextt.mobile`) ในโปรเจกต์เดียวกับ Web client ของเซิร์ฟเวอร์ → secret `IOS_GOOGLE_CLIENT_ID`
5. App Store Connect:
   - **App Privacy**: ตรงกับ `ios/Runner/PrivacyInfo.xcprivacy` (ไม่มีการติดตามผู้ใช้)
     — มี **Audio Data** (เสียงในสายเมื่อยินยอม, ข้อความเสียง, AI Minute Auto, เสียงประชุมใน ISAAC Notebook)
     และ **Other User Content** (บทถอดเสียง / สรุป / โน้ต)
     ใช้เพื่อ App Functionality, ผูกกับผู้ใช้, ไม่ใช้ติดตาม; ข้อความขอสิทธิ์ไมโครโฟนพูดถึงการโทร คำบรรยายสด
     การบันทึกเมื่อยินยอม AI Minute Auto และการอัดประชุมใน ISAAC Notebook
   - บัญชีทดสอบสำหรับผู้ตรวจ (เป็นผู้ใช้ทดสอบ ไม่ใช่บัญชีลูกค้าจริง)
   - หมายเหตุถึงผู้ตรวจ: ลบบัญชีได้ที่ โปรไฟล์ → บัญชีและความปลอดภัย → ลบบัญชี
     และเหตุผลที่ใช้ `UIBackgroundModes` → `audio` (ข้อความในข้อ 7.2)
6. ภาพหน้าจอ (ขนาดที่ App Store Connect รับจริง ณ พ.ย. 2569):
   - iPhone with Dynamic Island (medium display): **1206×2622** หรือ 1179×2556
   - iPad 13": **2064×2752** หรือ 2048×2732
   - ต้องเป็นภาพ RGB ไม่มี alpha channel — PNG ที่มีความโปร่งใสจะขึ้น "Your file couldn't be saved"
   - ชุดที่ใช้ส่งรอบแรกอยู่นอก git: `store-assets/iphone-6.3/`, `store-assets/ipad-13/`
7. iPad รองรับ Split View / Stage Manager แล้ว (`UIRequiresFullScreen = false`) ทดสอบหน้าสองช่องที่หลายขนาดหน้าต่าง
8. Pricing and Availability: ฟรี, ปิด Apple Silicon Mac และ Apple Vision Pro (ยังไม่ได้ทดสอบ),
   ไม่เปิดขายจีนแผ่นดินใหญ่ (ยังไม่มีเลข ICP)
9. เลขเวอร์ชันบนหน้า App Store ต้องตรงกับ build ที่แนบ (`pubspec.yaml` → CFBundleShortVersionString)

**สถานะ (30 พ.ย. 2569):** iOS 0.9.2 (build 245) ส่ง App Review แล้ว · App Store Connect app id `6832173903`

### 4.1 ส่งขึ้น TestFlight (ไม่ต้อง merge)

**สร้างใบรับรอง .p12 แบบไม่มี Mac** (เครื่องไหนก็ได้ที่มี openssl; เก็บ `dist.key` เป็นความลับ ห้ามเข้า git)

```bash
openssl req -new -newkey rsa:2048 -nodes -keyout dist.key -out dist.csr -subj "/emailAddress=you@example.com/CN=A I System/C=TH"
```

อัปโหลด `dist.csr` ที่ developer.apple.com → Certificates → **+** → Apple Distribution แล้วดาวน์โหลด `distribution.cer`

```bash
openssl x509 -inform DER -in distribution.cer -out dist.pem
```

```bash
openssl pkcs12 -export -legacy -inkey dist.key -in dist.pem -out dist.p12
```

(ตั้งรหัสผ่านตอน export → ใช้เป็น `IOS_DIST_CERT_PASSWORD`; openssl รุ่นเก่าไม่มี `-legacy` ให้ตัดออก)

**แปลงไฟล์เป็น base64 เพื่อใส่ secret**

```bash
base64 -w0 dist.p12
```

(macOS: `base64 -i dist.p12`, Windows: `certutil -encode dist.p12 out.txt` แล้วลบบรรทัด BEGIN/END)
ทำแบบเดียวกันกับ `.mobileprovision` และ `.p8`

**สั่งอัป:** GitHub → Actions → Flutter CI → **Run workflow** → เลือก branch → ติ๊ก **testflight** → Run
- เลขบิลด์ = เลขรอบของ CI (ไม่ซ้ำเอง), เวอร์ชันมาจาก `pubspec.yaml`
- ประมวลผลใน App Store Connect → TestFlight ราว 5–30 นาที แล้วเพิ่ม Internal Testers
- ไม่ต้องตอบคำถามการเข้ารหัส (ตั้ง `ITSAppUsesNonExemptEncryption = false` ไว้แล้ว)

### 4.x TestFlight แบบ External (ส่งรีวิว + ลิงก์สาธารณะ)

ใส่ GitHub Secrets (Settings → Secrets and variables → Actions) — ค่าเหล่านี้ส่งให้ Apple เท่านั้น ไม่อยู่ใน git:

| Secret | ค่า |
|---|---|
| `TF_REVIEW_SERVER` | URL เซิร์ฟเวอร์ (Space) ที่ผู้รีวิวของ Apple ใช้เข้าสู่ระบบ เช่น `https://moainext.moai-crm.com` |
| `TF_REVIEW_USER` / `TF_REVIEW_PASSWORD` | บัญชีทดสอบสำหรับผู้รีวิว (สร้างเองใน Space นั้น ข้อมูลตัวอย่างเท่านั้น) |
| `TF_CONTACT_FIRST` / `TF_CONTACT_LAST` | ชื่อ-นามสกุลผู้ติดต่อ |
| `TF_CONTACT_EMAIL` / `TF_CONTACT_PHONE` | อีเมล / โทรศัพท์ (รูปแบบ `+66…`) |
| `TF_FEEDBACK_EMAIL`, `TF_PRIVACY_URL` | (ไม่บังคับ) อีเมลรับ feedback, URL นโยบายความเป็นส่วนตัว |

สั่ง Actions → Flutter CI → Run workflow: ติ๊ก `testflight` + `testflight_external` (+ `whats_new`)
→ อัปโหลด → รอ Apple ประมวลผล → ตั้ง "What to Test"/Test Information/บัญชีทดสอบ → เพิ่มเข้ากลุ่ม
**External Testers** (เปิด Public Link) → ส่ง Beta App Review → ลิงก์ `https://testflight.apple.com/join/…` อยู่ใน Summary ของ run

อัปโหลดไปแล้วแต่ยังไม่ได้ส่ง: Run workflow ใส่ `tf_build_number` = เลขบิลด์ (ไม่ต้อง build ใหม่)
Apple รีวิว beta ปกติราว 1 วัน; อนุมัติแล้วลิงก์ใช้ติดตั้งได้ทันที

## 5. Huawei AppGallery (EMUI / HarmonyOS 2–4)

1. AppGallery Connect → สร้างแอป package `com.moai.nextt.mobile`
2. เปิด **Push Kit** (Grow → Push Kit) แล้วดาวน์โหลด `agconnect-services.json` → secret `AGCONNECT_SERVICES_JSON_BASE64`
3. Project settings → App signing:
   - ใช้ App Signing ของ AppGallery และคัดลอก SHA-256 ของกุญแจเซ็นไปใส่ AGC (Certificate fingerprint) และ env `ANDROID_APP_SHA256`
   - คัดลอก SHA-1 ไปสร้าง Android OAuth client ใน Google Cloud ด้วย ไม่งั้นเครื่องที่มี GBox / microG จะขึ้น "บัญชีผิดปกติ"
4. Credentials → OAuth 2.0 client (Server) → ค่า client id / secret → env `HMS_CLIENT_ID`, `HMS_CLIENT_SECRET`, app id → `HMS_APP_ID`
5. อัปโหลด AAB หรือ APK จาก artifact `app-huawei-appgallery`
6. Privacy statement และลิงก์ลบบัญชี เหมือน Google Play
7. แผนที่ใช้ OpenStreetMap: tile.openstreetmap.org มีนโยบายจำกัดการใช้งานหนัก
   ถ้าผู้ใช้เยอะให้ใช้ผู้ให้บริการ tile (เช่น MapTiler, Stadia) แล้วบิลด์ด้วย `--dart-define=NX_OSM_TILES=https://.../{z}/{x}/{y}.png`

## 6. เช็กลิสต์ทดสอบบนเครื่องจริง

- [ ] Android: แจ้งเตือนเข้า แตะแล้วเปิดหน้าถูก, เข้าสู่ระบบด้วย Google / LINE / OTP
- [ ] มือถือจอพับ (Galaxy Fold / Pixel Fold): กางแบน รายการซ้าย รายละเอียดขวา ไม่คร่อมรอยพับ, ท่าวางบนโต๊ะไม่แยกช่อง
- [ ] Huawei ไม่มี GMS: แจ้งเตือนผ่าน HMS, แผนที่ OSM, กด Google แล้วได้ข้อความแนะนำ GBox / microG หรือ LINE / OTP
- [ ] Huawei มี GBox หรือ microG: เข้าสู่ระบบด้วย Google ได้ และแจ้งเตือนมาครั้งเดียว
- [ ] iPhone: แจ้งเตือน, เข้าสู่ระบบด้วย Apple / Google / LINE, ข้อความขอสิทธิ์เป็นภาษาของเครื่อง
- [ ] iPad: Split View, Stage Manager, หมุนจอทุกทิศ
- [ ] ลบบัญชี (ใช้บัญชีทดสอบเท่านั้น): ยืนยัน OTP แล้วเข้าสู่ระบบด้วยบัญชีนั้นไม่ได้อีก ข้อมูลงานของธุรกิจยังอยู่
- [ ] อัดเสียงประชุมใน ISAAC Notebook (ปิดจอ / สลับแอป / สายเข้า / หูฟัง Bluetooth / เน็ตหลุด) — ทำตาม `QA_NOTEBOOK_RECORDING.md`

## 7. ไมโครโฟน · อัดเสียงเบื้องหลัง · นโยบายความเป็นส่วนตัว (ISAAC Notebook)

สิ่งที่แอปใช้ (ตรวจแล้วในโค้ด):

| แพลตฟอร์ม | ตั้งค่า | ใช้ทำอะไร |
|---|---|---|
| Android | `RECORD_AUDIO`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MICROPHONE`, `POST_NOTIFICATIONS`, `WAKE_LOCK` | อัดเสียงประชุม + การโทร |
| Android | `NotebookRecordingService` `android:foregroundServiceType="microphone"` (`startForeground(…, FOREGROUND_SERVICE_TYPE_MICROPHONE)` บน Android 10+) | อัดต่อเมื่อปิดจอ / สลับแอป, แจ้งเตือนมีปุ่ม หยุดชั่วคราว / อัดต่อ / จบ |
| Android | `FOREGROUND_SERVICE_PHONE_CALL`, `FOREGROUND_SERVICE_CAMERA` | โทรและวิดีโอคอล (ประกาศแยกใน Play Console ด้วย) |
| iOS | `NSMicrophoneUsageDescription` (Info.plist + `en.lproj` / `th.lproj`) | โทร/วิดีโอคอล, คำบรรยายสด, บันทึกในสายเมื่อยินยอม, AI Minute Auto, ISAAC Notebook, ข้อความเสียง |
| iOS | `UIBackgroundModes`: `audio`, `voip`, `fetch`, `remote-notification` | `audio` = อัดประชุมต่อเมื่อล็อกจอ + เล่นเสียงตอนล็อกจอ (ข้อ 7.2) |
| iOS | `PrivacyInfo.xcprivacy` → `NSPrivacyCollectedDataTypeAudioData` (Linked, ไม่ Tracking, App Functionality) | ตรงกับ App Privacy ใน App Store Connect |

### 7.1 Google Play — Foreground service types (microphone)

Play Console → App content → **Foreground service permissions** → เลือก `FOREGROUND_SERVICE_MICROPHONE`
→ ประเภทงาน **Microphone** → ใส่คำอธิบายและลิงก์วิดีโอด้านล่าง

**คำอธิบาย (ภาษาไทย — ร่าง)**

> MOAI NEXT ใช้ foreground service ชนิด microphone เฉพาะตอนที่ผู้ใช้กด "บันทึกเสียงประชุม" ในสมุดโน้ต ISAAC Notebook เอง
> ขณะแอปเปิดอยู่บนจอ การอัดต้องไม่หยุดเมื่อจอดับหรือผู้ใช้สลับไปดูเอกสาร/สไลด์ระหว่างประชุม
> ระหว่างอัดมีการแจ้งเตือนค้างไว้ตลอด แสดงเวลาที่อัด พร้อมปุ่ม หยุดชั่วคราว / อัดต่อ / จบ
> เซอร์วิสหยุดทันทีเมื่อผู้ใช้กดจบ ไม่เคยเริ่มเองหรือเริ่มจากเบื้องหลัง
> เสียงถูกส่งไปยังเซิร์ฟเวอร์ของธุรกิจผู้ใช้ (NEXTX) เพื่อถอดเป็นข้อความและสรุปเป็นโน้ตในสมุดเล่มนั้น
> ไมโครโฟนยังใช้ในการโทร/วิดีโอคอล (คำบรรยายสดเมื่อผู้ร่วมสายยินยอม) ซึ่งประกาศแยกเป็น phoneCall

**Description (English — draft)**

> MOAI NEXT starts a foreground service of type microphone only when the user taps "Record meeting" inside an
> ISAAC Notebook while the app is on screen. The recording must keep going when the screen turns off or the user
> switches to another app (for example to read slides or notes during the meeting). While recording, an ongoing
> notification shows the elapsed time with Pause / Resume / Stop actions. The service stops as soon as the user
> taps Stop; it is never started automatically or from the background. The audio is uploaded to the user's own
> business server (NEXTX) to produce a transcript and a summary note in that notebook. The microphone is also used
> in voice/video calls (live captions only when participants agree), declared separately as phoneCall.

**วิดีโอที่ต้องแนบ (30–90 วินาที, YouTube แบบ Unlisted หรือลิงก์ที่เปิดได้โดยไม่ต้องล็อกอิน)**

- [ ] เปิดแอป → ISAAC → AI Notebook → เปิดสมุด 1 เล่ม → แตะ **บันทึกเสียงประชุม**
- [ ] ให้เห็นหน้าขอสิทธิ์ไมโครโฟน (ติดตั้งใหม่หรือรีเซ็ตสิทธิ์ก่อนอัดวิดีโอ) และกดอนุญาต
- [ ] ดึงแถบแจ้งเตือนลง: เห็น "กำลังบันทึกเสียง" + เวลา + ปุ่ม หยุดชั่วคราว / อัดต่อ / จบ
- [ ] ปิดจอ ~10 วินาที แล้วเปิด: เวลาเดินต่อ คำถอดเสียงยังขึ้น
- [ ] สลับไปแอปอื่นแล้วกลับมา: ยังอัดอยู่
- [ ] กด หยุดชั่วคราว จากแจ้งเตือน → อัดต่อ → จบ
- [ ] หลังกดจบ แจ้งเตือนหายไป (เซอร์วิสหยุด) และสมุดขึ้น "กำลังประมวลผล…" แล้วได้โน้ตสรุป
- [ ] ใช้บัญชีทดสอบ / ข้อมูลทดสอบเท่านั้น ไม่มีข้อมูลลูกค้าจริงในวิดีโอ

### 7.2 App Store — หมายเหตุถึงผู้ตรวจ (Background audio)

ใส่ใน App Store Connect → App Review Information → Notes (ภาษาอังกฤษ):

> **Why `UIBackgroundModes` → `audio`:**
> 1. *Meeting recording (ISAAC Notebook).* The user starts a recording themselves (AI Notebook → open a notebook →
>    "Record meeting"). Recording continues when the screen locks or the user switches apps so a whole meeting is
>    captured; the system microphone indicator stays visible and the in-app bar offers Pause / Resume / Stop.
>    It stops when the user taps Stop. Audio is sent to the customer's own business server for transcription and a
>    summary note.
> 2. *Playback.* Notebook audio overviews and recorded calls/meetings keep playing when the screen locks
>    (AVAudioSession category playback), like a podcast.
> 3. Voice/video calls use `voip` + CallKit; live captions run only after the participants agree.
>
> The app never plays silent audio or keeps a session alive without a user-started recording or playback.
> To test: sign in with the demo account below → ISAAC → AI Notebook → "QA notebook" → Record meeting → lock the
> phone for 30 seconds → unlock → Stop. A summary note appears in the notebook after processing.

(ใส่บัญชีทดสอบและเตรียมสมุด "QA notebook" ไว้ในบัญชีนั้นก่อนส่ง)

### 7.3 ข้อความขอสิทธิ์ไมโครโฟน (iOS)

| ภาษา | ข้อความ |
|---|---|
| ไทย (`Info.plist`, `th.lproj`) | ใช้ไมโครโฟนสำหรับโทรและวิดีโอคอล, คำบรรยายสดและบันทึกเสียงในสาย (เมื่อคุณยินยอม) ให้ ISAAC สรุปการโทร, อัดเสียงประชุมใน ISAAC Notebook (อัดต่อได้แม้ปิดจอ) กับ AI Minute Auto และส่งข้อความเสียง |
| English (`en.lproj`) | Uses the microphone for voice and video calls, live call captions and call recording (only when you agree) so ISAAC can summarise calls, to record meetings in ISAAC Notebook (recording continues with the screen off) and AI Minute Auto, and for voice messages. |

### 7.4 นโยบายความเป็นส่วนตัว — ต้องเพิ่ม / แก้ (ร่าง)

หน้า Privacy policy บนเว็บ (ลิงก์เดียวกับที่ใส่ใน Play / App Store / AppGallery) ต้องมีหัวข้อนี้
อ้างอิงพฤติกรรมเซิร์ฟเวอร์ `backend/src/services/aiNotebookRecording/recordingLifecycle.js`

> ⚠ "ลบข้อมูลของฉัน" สำหรับบันทึกเสียงในสมุดมีที่เซิร์ฟเวอร์แล้ว (`DELETE /api/comm-ai/me/notebook-recordings`)
> แต่ยังไม่มีปุ่มในแอปและเว็บ — เพิ่มปุ่มก่อนเผยแพร่ข้อความนี้ หรือตัดข้อนั้นออกจนกว่าจะมี

**ไทย**

> **การบันทึกเสียงใน ISAAC Notebook**
> - เราบันทึกเสียงเมื่อคุณกดเริ่มอัดในสมุดโน้ตเท่านั้น และอาจอัดต่อขณะปิดจอจนกว่าคุณจะกดจบ
>   คุณมีหน้าที่แจ้งผู้ร่วมประชุมก่อนบันทึก
> - ข้อมูลที่เก็บ: ไฟล์เสียง, ข้อความถอดเสียง, โน้ตสรุป, ชื่อ/เวลา/ความยาวของการบันทึก และผู้ที่บันทึก
> - ใช้เพื่อถอดเสียง สรุป และตอบคำถามจากเนื้อหาในสมุดของธุรกิจคุณเท่านั้น ไม่ขาย ไม่ใช้เพื่อโฆษณา
>   การถอดเสียงและสรุปประมวลผลผ่านผู้ให้บริการ AI (OpenAI) ตามที่ธุรกิจตั้งค่าไว้
> - การเก็บรักษา: ใช้ระยะเวลาเดียวกับ "AI การสื่อสาร" ที่ผู้ดูแลธุรกิจตั้ง เมื่อครบกำหนด ไฟล์เสียงและบทถอดเสียง
>   รายบรรทัดจะถูกลบอัตโนมัติ ส่วนข้อความแหล่งข้อมูลและโน้ตสรุปจะเก็บไว้ในสมุด เว้นแต่ผู้ดูแลเลือกให้ลบด้วย
>   ถ้าธุรกิจยังไม่ได้ตั้งระยะเวลา จะเก็บไว้จนกว่าจะมีการลบ
> - การลบ: ลบบันทึกเสียงทีละรายการ, ลบทั้งสมุด (เสียงและข้อความในสมุดถูกลบทั้งหมด), เมนู **ลบข้อมูลของฉัน**
>   (ลบทุกบันทึกเสียงที่คุณอัดในธุรกิจนั้น พร้อมบทถอดเสียง แหล่งข้อมูล และโน้ตสรุปที่เกิดจากบันทึกนั้น)
>   และการลบบัญชี

**English**

> **Recordings in ISAAC Notebook**
> - Audio is recorded only after you start a recording in a notebook; it may continue with the screen off until you
>   tap Stop. You are responsible for telling other participants before recording.
> - We store the audio file, the transcript, the summary note, the recording's title / time / length and who made it.
> - It is used only to transcribe, summarise and answer questions about your business's notebook content. It is not
>   sold or used for advertising. Transcription and summaries are processed by an AI provider (OpenAI) as configured
>   by your business.
> - Retention follows the "Communication AI" retention period set by your business admin. When it passes, the audio
>   and line-by-line transcript are deleted automatically; the notebook source text and summary note are kept unless
>   the admin chooses to delete them too. If no period is set, recordings are kept until deleted.
> - Deletion: delete a single recording, delete the whole notebook, use **Delete my data** (removes every recording
>   you made in that business with its transcript, source and summary note), or delete your account.
