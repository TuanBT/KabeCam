<img src="docs/icon.png" width="96" alt="Icon KabeCam">

# KabeCam

Xem nhiều camera KBVision (Kabe) cùng lúc trên Mac, Windows và Android TV, qua mạng nội bộ.
Đây là dự án cá nhân, không phải ứng dụng chính thức của KBVision.

- Lưới nhiều camera, bấm đúp để phóng to một camera ở chất lượng HD
- Đánh dấu một hay nhiều camera muốn xem, cả trực tiếp lẫn xem lại (Mac và Windows)
- Ghim cửa sổ luôn nổi trên các app khác (Mac và Windows)
- Xem lại bản ghi trong ổ cứng đầu ghi (Mac và Windows): chọn ngày, bấm vào thanh thời gian, tua nhanh tới 8×
- Tự tìm đầu ghi theo số SN, không cần biết IP
- Chọn chất lượng, tỉ lệ hình, số camera

## Tải về

Vào mục [Releases](../../releases/latest):

| File | Dùng cho |
|---|---|
| `KabeCam-Mac.zip` | Mac chip Apple (M1 trở lên), macOS 12 trở lên. Cần cài thêm `ffmpeg` |
| `KabeCam-Windows.zip` | Windows 64-bit |
| `KabeCam-TV.apk` | Android TV, TV box |

## Mac

1. Giải nén `KabeCam-Mac.zip`, kéo `KabeCam.app` vào Applications, cài ffmpeg bằng `brew install ffmpeg`.
   Lần đầu mở, macOS sẽ chặn vì app không đăng ký với Apple: vào **System Settings → Privacy & Security**, bấm **Open Anyway**.
   (Hoặc tải mã nguồn rồi chạy `./run.command`.)
2. Ở màn đăng nhập, điền số SN, tên đăng nhập, mật khẩu của đầu ghi / camera rồi bấm **Đăng nhập**. App tự tìm IP theo SN.

Đăng nhập được thì thông tin được lưu vào `.env` và điền sẵn cho lần sau. Cũng có thể sửa trực tiếp trong `.env`.

### Chọn camera và ghim cửa sổ

- Nút chọn kênh (**Tất cả kênh**) trên thanh tiêu đề: đánh dấu những camera muốn xem. Khi xem lại, nút này nằm bên trái hàng nút điều khiển. Lựa chọn dùng chung cho cả hai chế độ và được nhớ cho lần sau.
- Nút **Ghim** (`⌘P`): cửa sổ luôn nổi trên các app khác, kể cả khi chuyển sang màn hình ảo (Space) khác. Bấm lần nữa để bỏ ghim. Cửa sổ hẹp thì các nút thu lại còn biểu tượng.

### Xem lại

Nút **Xem lại** trên thanh tiêu đề (`⌘R`) mở bản ghi của 5 phút trước, tất cả camera cùng lúc.

- Thanh thời gian tô xanh những lúc có ghi hình. Bấm hoặc kéo để chọn giờ, rê chuột để xem giờ.
  Lăn chuột trên thanh (hoặc bấm 4 giờ / 1 giờ / 15 phút) để phóng to, vuốt ngang để dời.
- Gõ giờ vào ô giờ rồi Enter: `14`, `14:30`, `1430`, `14h30` đều được.
- `‹ ›` đổi ngày. `1× 2× 4× 8×` tua nhanh.
- Phím cách: dừng / phát. `←` `→`: lùi / tới 10 giây, giữ Shift: 1 phút.
- `0`: tất cả camera, `1`–`9`: phóng to một camera (hoặc bấm đúp vào camera, bấm đúp lần nữa để quay lại).
- **Chụp ảnh** lưu hình đang xem vào `Ảnh/KabeCam`.
- Hết bản ghi thì tự sang đoạn kế tiếp. Bấm **Trực tiếp** để quay lại.

Nếu đồng hồ của đầu ghi lệch giờ thật hơn 1 phút, app hiện dải cam báo lệch bao nhiêu, kèm nút
**Chỉnh giờ đầu ghi** (đặt giờ và múi giờ theo máy tính, rồi bật tự chỉnh giờ qua Internet). Camera nào lấy giờ
từ đầu ghi sẽ hiện giờ khác camera tự lấy giờ, nên giờ in trên hình các kênh không khớp nhau.
Bản ghi đã có vẫn giữ giờ cũ.

Icon camera trên thanh menu: mở app, đánh dấu camera muốn xem, ghim, Cài đặt, Giới thiệu, thoát. Đóng cửa sổ thì app ngừng tải video nhưng vẫn nằm trên thanh menu.

Nút **Cài đặt** ở góc trên bên phải (`⌘,`). `⌘L` đăng xuất, `⌘F` toàn màn hình, `⌘Q` thoát.

Muốn có app để mở từ Applications: chạy `./build.sh` rồi kéo `build/KabeCam.app` vào Applications. Lần đầu mở, chọn **Allow** khi macOS hỏi quyền truy cập mạng nội bộ.

### Yêu cầu

- Mac ở cùng mạng nhà với đầu ghi / camera (xem từ xa qua SN chưa hỗ trợ)
- `ffmpeg` (`brew install ffmpeg`)
- Command Line Tools (`xcode-select --install`)

## Windows

Bản Windows không có màn đăng nhập, tài khoản nằm trong file `.env` cạnh `KabeCam.exe`.

1. Giải nén `KabeCam-Windows.zip`.
2. Mở file `.env` bằng Notepad, điền `SN`, `CAMERA_USER`, `CAMERA_PASSWORD` rồi lưu.
3. Bấm đúp `KabeCam.exe`. Đóng cửa sổ đen để tắt.

Muốn đổi cài đặt cũng sửa file `.env` đó (`CAMERA_SUBTYPE`, `ASPECT`, `CAMERA_CHANNELS`).

Ở góc trên bên phải có nút chọn kênh (đánh dấu một hay nhiều camera) và nút **📌 Ghim** (phím `P`) để cửa sổ luôn nổi trên các app khác. Khi xem lại, hai nút này nằm ở hàng nút điều khiển. Cửa sổ nhỏ thì rê chuột vào mới thấy nút.

Nút **⟲ Xem lại** ở góc trên bên phải (phím `R`) mở phần xem lại, giống bản Mac (xem mục [Xem lại](#xem-lại)).
Ảnh chụp được lưu vào thư mục Tải xuống. `Esc` để quay lại xem trực tiếp.

Máy Windows phải cùng mạng nội bộ với đầu ghi. Nếu Windows hiện cảnh báo SmartScreen, chọn **More info → Run anyway**.

### Tự đóng gói

Cần Go (`brew install go`).

```sh
./build-windows.sh --public   # bản công khai, .env để trống
./build-windows.sh            # gắn sẵn tài khoản trong .env
```

> **Chú ý:** bản gắn sẵn tài khoản chứa mật khẩu. Thư mục `dist/` đã được `.gitignore` bỏ qua, đừng đưa nó lên GitHub hay gửi cho người khác.

Phần phát video trên Windows dùng [go2rtc](https://github.com/AlexxIT/go2rtc) (giấy phép MIT).

## Android TV

Dùng cho FPT Play Box, Chromecast có Google TV (loại có remote) và các TV box chạy Android TV.

### Cài đặt

1. Trên TV, vào CH Play cài app **Downloader**.
2. Trong Cài đặt của TV, cho phép Downloader cài ứng dụng không rõ nguồn gốc.
3. Mở Downloader, nhập link file `KabeCam-TV.apk` ở mục [Releases](../../releases/latest), bấm Cài đặt.

Hoặc chép file APK vào USB rồi cắm vào box.

Mở KabeCam, nhập số SN, tên đăng nhập, mật khẩu. Lần sau app vào thẳng. TV box phải cùng mạng nhà với đầu ghi.

Remote: mũi tên để chọn camera, **OK** để phóng to HD hoặc thu nhỏ, **Quay lại** để về màn trước.

### Tự build

```sh
brew install openjdk@21 gradle
brew install --cask android-commandlinetools
sdkmanager --sdk_root=/opt/homebrew/share/android-commandlinetools "platforms;android-36" "build-tools;36.0.0"

./build-tv.sh             # bản công khai, có màn đăng nhập
./build-tv.sh --private   # gắn sẵn tài khoản trong .env
```

> **Chú ý:** bản `--private` chứa mật khẩu, chỉ cài lên TV của bạn.

Lần build đầu, khoá ký app được tạo trong `~/.kabecam/`. Hãy sao lưu thư mục này: mất khoá thì bản mới không cài đè được lên bản cũ.

## Khi bị lỗi

| Thông báo | Cách xử lý |
|---|---|
| Sai tên đăng nhập hoặc mật khẩu | Nhập lại. App không tự thử lại để tài khoản không bị khoá. |
| Không tìm thấy SN này | Kiểm tra `SN`, Mac có cùng mạng nhà không. Nếu biết IP thì điền `CAMERA_HOST`. |
| Không kết nối được | Kiểm tra đầu ghi đang bật, Mac có cùng mạng không. |
| Không có kênh này | Bỏ số kênh đó khỏi `CAMERA_CHANNELS`. |

File `.env` chứa mật khẩu, đã được `.gitignore` bỏ qua.
