## PDF Studio 1.7.2

- PDF を開いた直後に、ぼやけた表示が出てから遅れてくっきりするのを直しました（開いた直後に全ページを描き直していました）
- 拡大・縮小のあと、くっきりするまでの時間を短くしました（待ち時間を短くし、途中の倍率の描画をやめ、大きな図面の拡大ではむだな描き直しをしないようにしました）
- 画面に見えているページを先に描くようにしました
- 起動してから PDF が出るまでの時間を短くしました（ウィンドウを先に出して文書の準備を並行して進める・2 回目からの読み込みを速くする）

**インストール版**：`PDF-Studio-Setup-1.7.2.exe` をダウンロードし、PDF Studio を閉じてから実行してください。
**インストール不要版**：`PDF-Studio-1.7.2-win.zip` をダウンロードして展開し、中の `PDF Studio.exe` を起動してください。

---

- Fixed pages appearing blurry right after opening a PDF and becoming sharp only after a delay (all pages were being drawn twice).
- Pages become sharp sooner after zooming in or out (shorter wait, drawing for intermediate zoom levels is cancelled, and large drawings are no longer redrawn needlessly at high zoom).
- Pages visible on screen are now drawn first.
- Shortened the time from startup until the PDF appears (the window is shown first while the document is prepared in parallel, and loading is faster from the second launch).

---

- แก้ไขปัญหาที่หลังเปิด PDF หน้าจะแสดงแบบเบลอก่อนแล้วจึงคมชัดในภายหลัง (เดิมมีการวาดทุกหน้าซ้ำสองครั้ง)
- หลังซูมเข้าหรือซูมออก ภาพจะคมชัดเร็วขึ้น (ลดเวลารอ ยกเลิกการวาดของระดับซูมระหว่างทาง และไม่วาดแบบแปลนขนาดใหญ่ซ้ำโดยไม่จำเป็นเมื่อซูมมาก)
- วาดหน้าที่มองเห็นบนหน้าจอก่อน
- ลดเวลาตั้งแต่เริ่มโปรแกรมจนแสดง PDF (แสดงหน้าต่างก่อนและเตรียมเอกสารไปพร้อมกัน และโหลดเร็วขึ้นตั้งแต่การเปิดครั้งที่สอง)
