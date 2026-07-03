# GlitchGrid XAUUSD M5 EA (MT5)

EA สำหรับ MetaTrader 5, symbol **XAUUSD**, timeframe **M5** สร้างจากอินดิเคเตอร์ที่แนบมา:

- `MQL5/Indicators/GlitchIndex.ex5` — ไฟล์คอมไพล์ (ผู้เขียนเดิม: mladen) ใช้เป็นสัญญาณเข้าเทรดหลัก
- `MQL5/Indicators/TMA_Bands.mq5` — แถบ Triangular MA ใช้กรองสัญญาณ (ต้องราคาวิ่งเลยแถบก่อนถึงจะเข้าไม้)
- `MQL5/Indicators/StdDev.mq5` — วัดความผันผวน ใช้เป็นตัวกรองสภาพตลาด

EA อยู่ที่ `MQL5/Experts/GlitchGrid_XAUUSD_EA.mq5`

## วิธีติดตั้ง

1. เปิด MT5 → File → Open Data Folder
2. คัดลอก `GlitchIndex.ex5` และ `TMA_Bands.mq5` ไปที่ `MQL5/Indicators/`
   - คอมไพล์ `TMA_Bands.mq5` ด้วย MetaEditor (F7) ให้ได้ `TMA_Bands.ex5`
3. คัดลอก `GlitchGrid_XAUUSD_EA.mq5` ไปที่ `MQL5/Experts/` แล้วคอมไพล์
4. เปิดชาร์ต XAUUSD M5 → ลาก EA เข้าไป → เปิด "Allow Algo Trading"
5. **บัญชีต้องเป็นแบบ Hedging** ไม่ใช่ Netting เพราะ EA เปิด Buy และ Sell พร้อมกันได้ในเวลาเดียวกัน (ถ้าเป็น Netting ออเดอร์ฝั่งตรงข้ามจะไปหักลบกันแทนที่จะถือคู่กัน)

## จุดสำคัญที่ต้องตรวจสอบเอง (เพราะไฟล์ .ex5 เข้ารหัสไว้ อ่าน source ไม่ได้)

`GlitchIndex.ex5` เป็นไฟล์คอมไพล์แล้ว ผมไม่สามารถอ่าน logic ภายในได้ว่า buffer ไหนคือสัญญาณซื้อ/ขายจริง ๆ
จึงตั้งค่า default ไว้เป็น **buffer 0, โหมด zero-cross** (ตัดขึ้น/ลงเส้น 0 = สัญญาณซื้อ/ขาย) ซึ่งเป็นค่าที่พบบ่อยที่สุดสำหรับอินดิเคเตอร์ประเภทนี้ของ mladen — **แต่คุณควรเปิด Data Window ในชาร์ตแล้วเทียบค่ากับสีที่เห็นบนอินดิเคเตอร์ ว่าตรงกับพฤติกรรมจริงหรือไม่** ถ้าไม่ตรง ปรับได้ที่ input โดยไม่ต้องแก้โค้ด:

- `InpGlitchBufferIndex` — เลข buffer ที่จะอ่าน
- `InpGlitchMode` — `GLITCH_ZERO_CROSS` / `GLITCH_LEVEL_CROSS` / `GLITCH_COLOR_BUFFER`
- `InpGlitchUpLevel` / `InpGlitchDownLevel` — ถ้าใช้โหมด level cross
- `InpGlitchColorBuffer` — ถ้าใช้โหมด color buffer (อ่านค่าสถานะ 0/1)

## ระบบแก้ไม้ (Recovery / Grid) — ตอบคำถาม "buy sell พร้อมกันได้"

EA จัดการ **สอง basket แยกกัน** คือฝั่ง BUY และฝั่ง SELL โดยอิสระต่อกัน (แยกด้วย position type ภายใต้ magic number เดียวกัน) ทำให้ถือ Buy และ Sell ค้างพร้อมกันได้ตามที่ขอ (ต้องเป็นบัญชี Hedging):

- เปิดไม้แรกตามสัญญาณ (`InpInitialLot`)
- ถ้าราคาสวนทางไป `InpGridStepPips` จากไม้ล่าสุด → เปิดไม้เพิ่มทิศทางเดิม ลอทคูณด้วย `InpLotMultiplier` (ตั้งเป็น 1.0 = ไม้เท่าเดิมทุกไม้ ไม่ใช่มาร์ติงเกล)
- ปิดทั้ง basket เมื่อกำไรลอยรวมถึงเป้า (`InpBasketTPMoney` หรือ `InpBasketTPPips` แล้วแต่โหมด)

## เมื่อโดนลากยาว (runaway trend) จะแก้อย่างไร

**ต้องพูดตรง ๆ ว่า ไม่มีระบบ grid/แก้ไม้ไหนที่ "แก้" เทรนด์ที่วิ่งทางเดียวยาว ๆ ได้จริงด้วยการเปิดไม้เพิ่มเรื่อย ๆ** — ยิ่งเพิ่มไม้ยิ่งเพิ่มความเสี่ยง ถ้าเทรนด์ไม่กลับตัว บัญชีจะเสียหายหนักขึ้นเรื่อย ๆ (นี่คือความเสี่ยงพื้นฐานของ martingale/grid ทุกระบบ) สิ่งที่ EA นี้ทำได้คือ **จำกัดความเสียหาย ไม่ใช่ทำกำไรคืน**:

1. **`InpMaxGridLevels`** — จำกัดจำนวนไม้สูงสุดต่อ basket ห้ามเพิ่มไม้เกินนี้ไม่ว่าราคาจะไปไกลแค่ไหน
2. **`InpMaxBasketLots`** — จำกัดลอทรวมสูงสุดต่อ basket
3. **`InpMaxStdDevPoints`** — ถ้าความผันผวนสูงเกินกำหนด (มักเกิดตอนเทรนด์แรง/ข่าวแรง) EA จะ **หยุดเปิดไม้ใหม่ชั่วคราว** ไม่ไปสวนเทรนด์แรง ๆ เพิ่ม
4. **`InpUseHardSLAtMaxLevel` + `InpHardSLExtraPips`** — เมื่อถึงไม้สูงสุดแล้วราคายังวิ่งต่ออีก N pips ให้ **ปิดทั้ง basket ตัดขาดทุนจริง** แทนที่จะถือค้างไปเรื่อย ๆ
5. **`InpEquityStopPercent`** — เป็นสวิตช์ตัดวงจรระดับบัญชี ถ้า equity ลดลงจาก balance เกิน % ที่กำหนด EA จะ **ปิดโพซิชันทั้งหมดทันที** (ทั้ง Buy และ Sell) เพื่อรักษาทุนที่เหลือ และถ้าตั้ง `InpHaltAfterEquityStop = true` จะหยุดเทรดต่อในเซสชันนั้นจนกว่าจะรีสตาร์ท EA

สรุป: EA ควบคุมไม่ให้ "ลากยาวจนล้างพอร์ต" ได้ด้วยการจำกัดไม้/ลอท/ทุนตายตัว แต่ถ้าจะเอาชนะเทรนด์แรง ๆ ได้จริง ต้องอาศัยการปิดตัดขาดทุน (hard SL) ไม่ใช่การถือเพิ่มไปเรื่อย ๆ — ผมตั้ง default ให้ `InpUseHardSLAtMaxLevel = true` ไว้แล้วเพื่อไม่ให้ระบบกลายเป็น "ถือยาวไม่มีที่สิ้นสุด" โดยไม่ตั้งใจ

## Input สำคัญอื่น ๆ

| Input | ความหมาย |
|---|---|
| `InpMagic` | Magic number แยก EA นี้จากตัวอื่น |
| `InpMaxSpreadPoints` | ไม่เข้าไม้ถ้าสเปรดกว้างเกินกำหนด |
| `InpUseTMAFilter` | ต้องราคาหลุดกรอบ TMA Bands ก่อนถึงยืนยันสัญญาณ Glitch |
| `InpMinStdDevPoints` | ข้ามการเทรดถ้าตลาดนิ่งเกินไป (ผันผวนต่ำกว่าค่านี้) |

## ทดสอบก่อนใช้เงินจริง

รัน Strategy Tester (MT5) แบบ visual/every-tick บนข้อมูลย้อนหลัง XAUUSD M5 อย่างน้อยหลายเดือนที่มีทั้งช่วง sideway และช่วงเทรนด์แรง ก่อนนำไปเทรดจริง โดยเฉพาะทดสอบช่วงข่าวแรง (NFP, FOMC) เพื่อดูว่า equity stop และ hard SL ทำงานตามที่ตั้งใจหรือไม่
