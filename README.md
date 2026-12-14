# wowVPN — Encrypted Tunnel

<p align="center">
  <strong>Fast, clean, and modern VPN client for Android (built on Hiddify / sing-box)</strong><br>
  <strong>کلاینت VPN سریع، ساده و مدرن برای اندروید (مبتنی بر هسته Hiddify / sing-box)</strong>
</p>

<p align="center">
  <a href="https://github.com/matinm4/wowvpn/releases/latest">
    <img src="https://img.shields.io/github/v/release/matinm4/wowvpn?style=for-the-badge&label=Download%20APK&color=00d084" alt="Download APK">
  </a>
</p>

---

## Screenshots | تصاویر برنامه

| Disconnected / آماده اتصال | Connecting / در حال اتصال | Connected / متصل | Servers / لیست سرورها |
| :---: | :---: | :---: | :---: |
| ![Disconnected](docs/screenshots/home-disconnected.png) | ![Connecting](docs/screenshots/home-connecting.jpg) | ![Connected](docs/screenshots/home-connected.jpg) | ![Servers](docs/screenshots/servers-list.jpg) |

---

## Download | دانلود اپلیکیشن

You can download the latest Android APK directly from the [GitHub Releases](https://github.com/matinm4/wowvpn/releases/latest) page:

می‌توانید آخرین نسخه فایل نصبی اندروید (APK) را مستقیماً از بخش [GitHub Releases](https://github.com/matinm4/wowvpn/releases/latest) دانلود کنید:

- **`app-arm64-v8a-release.apk`** *(Recommended / پیشنهادی)* — For most modern Android phones (64-bit ARM).
- **`app-armeabi-v7a-release.apk`** — For older 32-bit ARM Android devices.
- **`app-x86_64-release.apk`** — For x86_64 devices and emulators.
- **`app-release.apk`** — Universal APK (works on all Android architectures, larger file size).

---

## English

### Features
- **One-Tap Connect**: Clean dark UI with instant connection status, live latency (ms), and session timer.
- **Auto Server Selection**: Automatically picks the best available server and keeps your connection stable.
- **Per-Server Ping**: Test latency on individual servers or let Auto mode handle it.
- **Modern Protocols**: Powered by `sing-box` with support for VLESS, REALITY, XHTTP, gRPC, Shadowsocks, and more.

### Build from Source
1. Make sure Flutter SDK and Android SDK are installed.
2. Fetch dependencies:
   ```bash
   flutter pub get
   ```
3. (Optional) Configure your own signing keystore in `android/key.properties` (never commit `key.properties` or `.jks` files).
4. Build release APKs:
   ```bash
   flutter build apk --release
   ```

---

## فارسی

### امکانات
- **اتصال تک‌لمسی**: رابط کاربری تیره و مدرن همراه با نمایش وضعیت اتصال، پینگ لحظه‌ای (ms) و زمان‌سنج نشست.
- **انتخاب خودکار سرور (Auto)**: انتخاب خودکار بهترین سرور در دسترس و حفظ پایداری اتصال.
- **تست پینگ سرورها**: امکان بررسی پینگ هر سرور به‌صورت جداگانه در لیست سرورها.
- **پشتیبانی از پروتکل‌های مدرن**: مبتنی بر هسته `sing-box` با پشتیبانی از VLESS، REALITY، XHTTP، gRPC، Shadowsocks و...

### ساخت نسخه از سورس کد
۱. مطمئن شوید Flutter SDK و Android SDK نصب هستند.
۲. دریافت وابستگی‌ها:
   ```bash
   flutter pub get
   ```
۳. (اختیاری) تنظیم کلید امضای اختصاصی در فایل `android/key.properties` (هرگز فایل‌های `key.properties` یا `.jks` را در گیت کامیت نکنید).
۴. ساخت فایل APK نسخه نهایی:
   ```bash
   flutter build apk --release
   ```

---

## Credits
Built on top of [hiddify/hiddify-app](https://github.com/hiddify/hiddify-app).
