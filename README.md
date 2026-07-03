# GlitchGrid XAUUSD M5 EA (MT5)

EA สำหรับ MetaTrader 5, symbol **XAUUSD**, timeframe **M5** สร้างจากอินดิเคเตอร์ที่แนบมา:

- `MQL5/Indicators/GlitchIndex.ex5` — ไฟล์คอมไพล์ (ผู้เขียนเดิม: mladen) ใช้เป็นสัญญาณเข้าเทรดหลัก (`GlitchIndex_source.mq5` คือ source จริงที่ใช้ยืนยัน logic)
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

## Glitch Index — ยืนยันจาก source จริงแล้ว (`GlitchIndex_source.mq5`)

ผู้ใช้ส่ง source (.mq5) ตัวจริงมาให้ภายหลัง ทำให้รู้ logic ที่แน่นอน (ไม่ต้องเดาอีกต่อไป):

- คำนวณค่า `val = (close - sma*roc) / close * 100` แล้วจัดสถานะสีลง buffer:
  - `val > Level2` → สี LimeGreen, color-state **1** (bull แรง)
  - `val > Level1` → สี Green, color-state **2** (bull อ่อน)
  - `val < -Level2` → สี OrangeRed, color-state **4** (bear แรง)
  - `val < -Level1` → สี FireBrick, color-state **3** (bear อ่อน)
  - นอกนั้น → สีเทา, color-state **0** (เฉย ๆ)
  - ค่า default ของอินดิเคเตอร์เอง: `inpSmaPeriod=30, inpLevel1=2, inpLevel2=5`
- Buffer 0/2 = ค่าตัวเลข (`histo`/`val`), **buffer 1/3 = color-state (0-4)** ที่ EA ใช้อ่านสัญญาณจริง

EA เรียก `iCustom` พร้อมส่งพารามิเตอร์ตรงตามอินดิเคเตอร์ (`InpGlitchSmaPeriod`, `InpGlitchLevel1`, `InpGlitchLevel2` — ค่า default ตรงกับอินดิเคเตอร์เป๊ะ) แล้วอ่าน **color-state buffer** (`InpGlitchColorBuffer`, default 1) สัญญาณจะเกิด **ตอนสีเปลี่ยนเข้าโซนใหม่ครั้งแรก** (เช่น จากเทา/แดง กลายเป็นเขียวครั้งแรก = สัญญาณซื้อ) ไม่ใช่ทุกแท่งที่ยังอยู่ในโซนสีเดิม:

- `InpGlitchRequireStrong = false` (default) → ใช้ทั้งโซนอ่อน (2/3) และแรง (1/4) เป็นสัญญาณ
- `InpGlitchRequireStrong = true` → รอเฉพาะโซนแรง (color 1 หรือ 4) เท่านั้นถึงจะเข้าไม้ (สัญญาณน้อยลงแต่มั่นใจกว่า)

ถ้าคุณปรับ `inpSmaPeriod/inpLevel1/inpLevel2` ของอินดิเคเตอร์บนชาร์ตเอง ให้ปรับ `InpGlitchSmaPeriod/InpGlitchLevel1/InpGlitchLevel2` ใน EA ให้ตรงกันด้วย ไม่งั้น EA จะอ่านค่าจากอินดิเคเตอร์คนละชุดกับที่แสดงบนชาร์ต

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
