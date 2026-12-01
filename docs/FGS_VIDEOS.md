# วิดีโอสาธิต Foreground service (Google Play)

Play Console → เนื้อหาแอป → **สิทธิ์สำหรับบริการที่ทำงานอยู่เบื้องหน้า** ต้องมีลิงก์วิดีโอ 1 คลิปต่อประเภท

| ประเภท | งานที่เลือกในฟอร์ม | ไฟล์ |
|---|---|---|
| `FOREGROUND_SERVICE_PHONE_CALL` | Voice over Internet Protocol (VoIP), Telecom API | `1-phone-call.mp4` |
| `FOREGROUND_SERVICE_MICROPHONE` | อินพุตเสียงเบื้องหลัง | `2-microphone.mp4` |
| `FOREGROUND_SERVICE_CAMERA` | การสตรีมจากกล้องที่ทำงานอยู่เบื้องหลัง | `3-camera.mp4` |

## อัดวิดีโอ

1. ต่อมือถือ Android กับคอม (USB debugging เปิด) ติดตั้ง build ล่าสุดจาก Internal testing
2. ล็อกอินด้วย **บัญชีทดสอบ** ใช้ข้อมูลตัวอย่างเท่านั้น ห้ามมีข้อมูลลูกค้าจริงในวิดีโอ
3. เตรียมมือถือเครื่องที่ 2 (บัญชีทดสอบอีกคน) ไว้รับ/โทรสาย
4. รัน `powershell -ExecutionPolicy Bypass -File scripts\record_fgs_demo.ps1` แล้วทำตามขั้นตอนบนจอ
   ไฟล์อยู่ที่ `D:\NEXTX Kit\release\fgs-videos`

**เครื่องที่ไม่มี `screenrecord`** (เช่น Huawei/HarmonyOS) สคริปต์จะหยุดพร้อมแจ้ง — ให้ใช้ตัวอัดหน้าจอของเครื่อง
(ปัดแผงควบคุม → บันทึกหน้าจอ) อัดทีละคลิปตามขั้นตอนเดียวกัน แล้วตั้งชื่อไฟล์ตามตาราง
ก่อนอัปโหลดให้เปิดดูทุกคลิป ตัดช่วงที่เห็นชื่อ/ข้อความของคนจริงออก (เช่น หน้ารายการแชท)

## สถานะ

ส่งแล้ว 1 ธ.ค. 2569 พร้อม Production build 12:
`1` https://youtu.be/J28k7XVf3-I · `2` https://youtu.be/8KifxUwLctY · `3` https://youtu.be/pBV5bMZkPSE

## อัปโหลด YouTube

ตั้ง **Visibility: Unlisted** · Made for kids: **No** · ปิดโฆษณา · ไม่จำกัดอายุ

**1-phone-call.mp4**
- Title: `MOAI NEXTT – Foreground service: phoneCall (VoIP call)`
- Description: `Demo for Google Play review. A VoIP call between two test users: incoming call screen, ongoing call notification while the app is in the background and the screen is off, hang up stops the service.`

**2-microphone.mp4**
- Title: `MOAI NEXTT – Foreground service: microphone (meeting recording)`
- Description: `Demo for Google Play review. The user starts "Record meeting" in ISAAC Notebook; recording continues with the screen off and in another app, with Pause / Resume / Stop in the ongoing notification. Stop ends the service.`

**3-camera.mp4**
- Title: `MOAI NEXTT – Foreground service: camera (video call)`
- Description: `Demo for Google Play review. A video call between two test users; the camera keeps streaming to the other participant while the call is minimized or the user is in another app. Hang up stops the service.`

ส่งลิงก์ทั้ง 3 มา แล้วกรอกลงฟอร์ม (เลือกงานตามตารางด้านบน + วางลิงก์ → บันทึก)
