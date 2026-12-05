# ตั้งค่า Apple Developer สำหรับวิดเจ็ต iOS (NextxWidgets)

Target `NextxWidgets` (Widget Extension) อยู่ใน `ios/Runner.xcodeproj` แล้ว ก่อน CI จะเซ็นและส่ง TestFlight ได้ ต้องทำขั้นตอนข้างล่างใน **developer.apple.com › Certificates, Identifiers & Profiles** หนึ่งครั้ง

## 1. สร้าง App Group
Identifiers › **+** › **App Groups** › Identifier: `group.com.moai.nextt.mobile`

## 2. เปิด App Groups ให้ App ID ของแอป
Identifiers › `com.moai.nextt.mobile` › ติ๊ก **App Groups** › **Configure**
- เลือก `group.com.moai.nextt.mobile`
- กด **Save**

## 3. ลงทะเบียน App ID ของวิดเจ็ต
Identifiers › **+** › **App IDs** › **App**
- Bundle ID (Explicit): `com.moai.nextt.mobile.NextxWidgets`
- Capabilities: ติ๊ก **App Groups** แล้ว Configure เลือก `group.com.moai.nextt.mobile`

## 4. ทำ Provisioning Profile ใหม่ (ชนิด App Store, ใช้ Distribution certificate เดิม)
- **แอป:** Profiles › เลือก profile เดิมของ `com.moai.nextt.mobile`
  - Edit › Save หรือสร้างใหม่ ต้อง regenerate เพราะ App ID เปลี่ยน
  - Download
- **วิดเจ็ต:** Profiles › **+** › **App Store Connect**
  - App ID `com.moai.nextt.mobile.NextxWidgets`
  - certificate เดิม
  - ตั้งชื่อ เช่น `MOAI NEXT Widgets AppStore`
  - Download

## 5. ใส่ GitHub Secrets (repo `krilerd-o/nextx-mb` › Settings › Secrets and variables › Actions)
บน Mac:
```
base64 -i App.mobileprovision | pbcopy       # วางใน IOS_PROFILE_BASE64 (แก้ค่าเดิม)
base64 -i Widgets.mobileprovision | pbcopy   # วางใน IOS_WIDGET_PROFILE_BASE64 (สร้างใหม่)
```

## CI ตรวจอะไรบ้าง
- profile ทั้งสองตัวต้องมี App Group `group.com.moai.nextt.mobile`
- profile วิดเจ็ตต้องเป็นของ `com.moai.nextt.mobile.NextxWidgets`
- ถ้าขาด profile:
  - รอบที่สั่ง `testflight` จะล้มเหลวพร้อมข้อความบอกสาเหตุ
  - รอบอื่นจะขึ้นคำเตือนแล้วข้ามการทำ IPA ที่เซ็นแล้ว
