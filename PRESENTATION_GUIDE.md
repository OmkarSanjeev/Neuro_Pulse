# NeuroPulse – Exhibition Presentation Guide (Team Synapse)

## 1. Audit summary

**Headline: your repo is ahead of your deck.** The slides describe the older pulse-only build. The latest build (`Driver_armdrift/`) has the arm-drift test wired in and passing simulation.

I installed Icarus Verilog and ran all four testbenches in `Driver_armdrift/simulation/rtl/`. All pass:

| Testbench | Result |
|---|---|
| `tb_i2c_sensor_reader` | PASS – reads MAX30102 + **two** MPU6050s, recovers from a lost sensor |
| `tb_neuropulse_rtl` | PASS – RR/BPM, risk confirmation (10 s), long-gap re-anchor, tilt |
| `tb_arm_drift` | PASS – 0/0 deg → no drift; 20 deg drop → drift; 4 deg diff → no flag; 6 deg diff → flag; sensor loss and movement rejected |
| `tb_neuropulse_system` | PASS – full path: 501 I2C samples → LMS → 10 peaks → 60 BPM → LOW. KEY1 arm test → drift → risk HIGH (2); equal movement → risk LOW |

These are RTL simulations (Icarus), not hardware runs. Your slides cite ModelSim; the README says the testbenches target Questa/ModelSim.

### Deck vs repo

| Deck says | Repo says | Action |
|---|---|---|
| Arm test "proposed", not in build (slides 1, 2, 5, 6, 7, 9, 10) | `arm_drift_test` is instantiated in `stroke_screen_top`, fused in `risk_fusion_engine`, and has a passing testbench. Two MPU6050s, KEY1 starts the test, LCD shows the arm screens. | **Update slides**, but say "verified in simulation; not yet tested on the board" unless you have bench evidence. |
| "Pulse risk only" | Fusion: a completed drift flag forces overall risk to HIGH. The pulse score is otherwise used. | Update slide 6 and slide 5, objective 4. |
| "Better LMS: normalise the update" listed as future scope | `lms_adaptive_filter.v` already says "fixed-point normalized LMS (NLMS)" with a NORMALIZE state. | Move it to "done", or say "normalised in the latest RTL, benefit not yet measured on board". |
| Two RTL bugs "fixed in simulation only" | The latest RTL uses `WINDOW_LEN = 8`. It also adds a 5-interval median BPM and a PPG smoother. | Good. Keep the honest wording. Retest the 800→1000 ms transition: the median may resolve the 68 vs 66.7 BPM discrepancy. |
| 10.5 → 1.4 BPM error, 77–98 % AF-like flagged (Python) | **No Python scripts are in the repo.** | Bring the scripts and plots on a laptop. If a judge asks "show me", you need them. |
| (not on slides) Resource and timing: README says 5,569 LE, +4.012 ns slack at 50 MHz | No Quartus reports are committed. The older revision-patch note says a previous `Driver/` build had Fmax 12.06 MHz and -62.9 ns slack. | Bring the Quartus Timing Analyzer screenshot for the **final** build. Don't quote the 4.012 ns unless you can show it. |
| Slide 8: neurologist consultation | Consistent with the repo's cautious wording. | Keep. It is an expert opinion, not validation. |

### What is strong
- The deck is honest: it says non-diagnostic, synthetic is not clinical, and hardware results are single readings.
- The repo is well organised and has self-checking testbenches.
- There is an end-to-end chain: sensors → RTL → LCD, LEDs and UART → BLE → dashboard.
- The landing page (`docs/index.html`) is a good leave-behind QR target.

### Honest weak spots (know these before judges ask)
1. No ECG or reference comparison, and no volunteer trial. The hardware evidence is one 83 BPM LCD reading and one 90 BPM dashboard capture.
2. The LMS benefit is measured only on synthetic data, not on the board.
3. The 20 %, 45 % and 5 deg thresholds are bench parameters, not clinical cut-offs.
4. The PPG alone cannot diagnose AF. Arm drift from wrist-mounted MPU6050s is not the clinical FAST test (face and speech are not covered).
5. The DE2-115 is a bench board, not portable. The Rs. 5,000 target is a future goal.

---

## 2. Fix the deck tonight (about 30 min)

Priority order:
1. **Slide 2, 5, 6, 7, 9 and 10:** change "proposed" to "implemented in RTL, simulation-verified, board test pending". Delete any claim you cannot demo.
2. **Slide 6 (methodology):** change the arm block to "Two MPU6050 → pitch/roll → drift if left/right differ by 5 deg or more". Change the risk block to "Pulse + arm fusion: drift → HIGH".
3. **Slide 9 (outcomes):** add one line, "4/4 self-checking testbenches pass (I2C, pulse, arm drift, full system)". Keep the "synthetic" labels.
4. Keep the speaker notes' caveats. Do not add the word "detects stroke". Use "screening prototype".
5. Export a PDF copy of the deck as a backup. Put it on a phone and a USB stick.

I can make these edits in the PPTX if you want. Say the word.

---

## 3. Demo plan (the thing judges remember)

**Setup (do tonight, then once more tomorrow morning):**
- Power the DE2-115 and program the **latest** `Driver_armdrift` build. Check the LEDs: LEDG0 = PPG alive, LEDG5 = finger, LEDG6 = sensor ready. LEDG4 and LEDG7 must be OFF (I2C errors).
- Open the BLE dashboard on a phone or laptop (`Driver/neuropulse_dashboard/index.html`). Pair it before the crowd arrives.
- Have a screen recording of a successful run on your phone. Hardware often fails on exhibition day.

**Live demo (about 90 s):**
1. Finger on the MAX30102. Show BPM on the LCD and the dashboard.
2. Wait about 10 s. Explain the risk confirmation delay ("so one bad beat doesn't flash an alarm").
3. Press KEY1 for the arm test: both arms out, wait for the countdown, then drop one arm. Show the drift flag and the HIGH risk.
4. Optional: wave your hand during pulse reading, to show motion noise and the LMS reference.

**If hardware fails:** play the recording, then show the simulation waveform (ModelSim/Questa) or `tb_neuropulse_system` console output.

---

## 4. Presentation script (5 min; adjust to the slot)

| Time | Slide | What to say |
|---|---|---|
| 0:00 | 1 | "We're Team Synapse, guided by Prof. Aralimarad. NeuroPulse is an FPGA prototype that screens two warning signs related to stroke: an irregular pulse and a sinking arm." |
| 0:20 | 2–3 | "Stroke is often noticed late. AFib can cause clots. A sinking arm is the A in FAST. We chose an FPGA because every stage is visible hardware you can inspect." |
| 0:50 | 4 | "Three gaps: single signal, motion ruins PPG, software hides hardware cost." |
| 1:10 | 5–6 | Walk the pipeline left to right: sensors → baseline removal → LMS motion cancel → peak and RR → irregularity score over 8 beats (20 % / 45 %) → fused with the arm test → LCD, LEDs, BLE. |
| 2:00 | 7–8 | "We met Dr. Naveen Masaraddi, neurologist at HSK Hospital. He confirmed both indicators are meaningful. That is an expert opinion, not a clinical trial." |
| 2:30 | **Demo** | Run the demo above. |
| 4:00 | 9 | "Four testbenches pass. In simulation the steady state is correct at 75 and 60 BPM. On the board we have early bring-up readings. The synthetic studies suggest the LMS cuts error from 10.5 to 1.4 BPM. Not clinical data." |
| 4:30 | 10 | "Next: ECG comparison, a volunteer trial under ethics approval, timing and power analysis, then a portable version." |
| 4:50 | 11 | "Thank you. Questions?" |

Split speaking roles: one person on motivation and problem, one on RTL and pipeline, one on demo and results.

---

## 5. Likely questions and honest answers

**Does it detect stroke?** No. It's a non-diagnostic academic prototype that screens two indicators. A LOW result doesn't mean "no stroke".

**How accurate is it?** We haven't measured accuracy against ECG. We have simulation checks and single hardware readings. The Python studies are synthetic. A clinical comparison is the next step.

**Why an FPGA instead of a microcontroller?** It makes timing and word lengths explicit, lets us run stages in parallel, and gives a path to a low-power ASIC. We don't claim it beats an MCU on accuracy.

**What does the LMS do?** The accelerometer gives a motion reference. A 4-tap adaptive filter learns how motion leaks into the PPG and subtracts it. It's normalised (NLMS) in the latest RTL. We have only synthetic evidence for the benefit.

**Why 20 % and 45 %?** Bench-chosen parameters, not clinical cut-offs. They'd need tuning on real data.

**Can PPG diagnose AFib?** No. It can only flag irregularity. Diagnosis needs ECG.

**How does the arm test work?** Both wrists carry an MPU6050. After KEY1 and a countdown, the gravity-referenced angle at each wrist is measured. A left/right difference of about 5 deg or more flags drift. We verified 4 deg → no flag and 6 deg → flag in simulation.

**What about face and speech?** Not covered. Future work.

**What's the Fmax and resource use?** *Only quote what the Quartus report shows.* The README claims 5,569 LE with positive slack at 50 MHz for the final build; confirm it on screen before saying so.

**Why 68 BPM for 800→1000 ms in simulation?** 900 ms mean → 66.7 BPM. This was unresolved in the deck. The latest RTL uses a 5-interval median, so rerun and report the new value.

**Cost / portability?** The DE2-115 is a bench platform. A future version targets a low-power FPGA or ASIC and parts within Rs. 5,000.

---

## 6. Tomorrow checklist
- [ ] Charge laptop and phone. Bring chargers, a power strip and the DE2-115 power supply.
- [ ] Board programmed with the latest `Driver_armdrift` build; MAX30102 and both MPU6050s wired and tested tonight.
- [ ] Dashboard paired. Demo video on phone.
- [ ] PPTX plus PDF copy on laptop, phone and USB.
- [ ] Quartus timing and resource screenshots for the final build.
- [ ] Python scripts and plots for the synthetic studies.
- [ ] Waveform screenshots from the testbenches.
- [ ] Printed report, with the cautious wording from `NeuroPulse_Report_Revision_Patch.md`.
- [ ] Photo and details for the neurologist consultation (slide 8).
- [ ] Landing page QR (`docs/index.html`).
- [ ] Sleep.
