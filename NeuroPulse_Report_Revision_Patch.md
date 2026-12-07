# NeuroPulse report revision patch

This patch supplies evidence-aligned replacement wording for the project report. The supplied report is a PDF and no editable report source was present in the workspace, so the original PDF has not been altered. Do not replace missing measurements with estimates or invented clinical results.

## Recommended revised title

**NeuroPulse: FPGA-Based PPG and Motion-Sensing Prototype for Exploratory Physiological Monitoring**

This title describes the current demonstrated scope without claiming stroke detection or validated stroke-risk assessment.

## Replacement abstract

NeuroPulse is an educational, non-diagnostic FPGA prototype for acquiring and processing photoplethysmography (PPG) and inertial-sensor data. A MAX30102 PPG module and an MPU6050 accelerometer/gyroscope are connected to an Altera DE2-115 board. The RTL demonstrates I²C sensor acquisition, PPG baseline removal, an LMS filtering stage, pulse-peak and RR-interval processing, heart-rate calculation, a pulse-irregularity score, accelerometer-derived tilt, LCD/LED output, and UART telemetry to a BLE bridge.

The current integrated build does not perform the two-arm drift test: the arm-drift module is present in the source, but its completion signal is tied low in the integrated DSP core. Consequently, the displayed overall category is based on the pulse score and does not fuse a measured arm-drift result. Demonstrations reported here include ModelSim RR-interval cases at 800 ms and 1000 ms and individual hardware/dashboard observations. These observations demonstrate signal-path operation only. No ECG-referenced dataset, clinically labeled cohort, diagnostic accuracy study, or clinical validation is reported. The prototype cannot diagnose atrial fibrillation or stroke, predict future stroke, or rule out either condition.

**Keywords:** FPGA, photoplethysmography, pulse-interval processing, accelerometer, RTL, non-diagnostic prototype.

## Replacement conclusion

The project demonstrates an FPGA-based sensor acquisition and signal-processing path for PPG and inertial data, with pulse-interval and heart-rate processing, an irregularity score, tilt display, and UART/BLE telemetry. The current integrated design does not enable the two-arm drift test, so the overall displayed category does not combine arm-drift and pulse results. Simulation and individual hardware observations show that parts of the acquisition and display path operate; they do not establish clinical performance.

The available results do not measure sensitivity, specificity, false-alert rate, or agreement with ECG or a clinical stroke assessment. The prototype should therefore be presented as an engineering proof of concept for exploratory physiological monitoring, not as a stroke-risk detector, stroke detector, or atrial-fibrillation diagnostic device. Future work should first close FPGA timing, document repeatable bench tests, connect and validate the arm-test path if it remains in scope, and obtain appropriate ethics and clinical oversight before collecting participant data.

## Corrections to the results and implementation sections

1. **Arm-drift integration:** Replace statements that the integrated system completes arm-drift testing or combines it into the overall category. State that the RTL module exists but is not active in the integrated core. The current source sets `drift_test_done` to a constant zero. Treat the observed 46.2° value as accelerometer tilt, not a measured arm-drift asymmetry result.

2. **RR-to-BPM transition:** For a transition from 800 ms to 1000 ms, the mean interval is 900 ms and `60,000 / 900 = 66.7 BPM`, which rounds to 67 BPM. Table 5.1 reports 68 BPM. Rerun or inspect the exact RTL timing before calling this a correct transition result. If 68 is the observed simulation value, report the discrepancy and explain it rather than presenting it as the expected rounded result.

3. **Quartus resource and timing results:** The existing `Driver/output_files` fitter report dated 12 November 2026 reports 5,203 logic elements, 1,284 registers, zero memory bits, and eight 9-bit embedded multiplier elements. The accompanying timing summary reports `CLOCK_50` Fmax of 12.06 MHz and worst slow-corner setup slack of -62.904 ns against the 50 MHz clock constraint. This is not timing closure at 50 MHz. Identify the exact build/revision used, report these as implementation results, and resolve timing before claiming operation at 50 MHz.

4. **Power and battery:** The available Quartus output does not contain a completed Power Analyzer report. Remove the 190 mW power figure until a measured or tool-generated value with assumptions is available. The stated 1000 mAh / 100 mA runtime is 10 hours ideal, not 37 hours, before conversion losses. Either correct the arithmetic and state the assumptions or remove the runtime estimate until measured.

5. **Hardware observations:** Keep the LCD 83 BPM observation and the dashboard 90 BPM observation as separate captures unless synchronized logs prove they are simultaneous. Add date/time, sensor placement, capture duration, and repeat count if those records exist. Do not call the difference agreement or validation without a reference measurement.

6. **Clinical claims:** Replace “clinically meaningful stroke indicators,” “early stroke detection,” “stroke-risk prediction,” and “validated results” with precise engineering descriptions. A clinician consultation can inform requirements, but it is not a clinical validation study. State explicitly that the report contains no participant cohort, ECG reference, clinical labels, or diagnostic-performance analysis.

7. **Thresholds and risk colors:** Describe the 20%, 45%, and 5° thresholds as prototype parameters chosen for bench demonstration, not clinical cutoffs. Rename the displayed levels to “prototype pulse score” or similar, and state that “LOW” does not mean stroke or AF is absent.

## Evidence still needed before the report can claim performance

- A documented test protocol, raw input records, build/version identifiers, and expected-versus-observed results for each test case.
- Repeatable sensor measurements compared against a suitable reference (for pulse rate/rhythm, ECG-based reference; for stroke symptoms, clinician-led assessment under an approved protocol).
- A prespecified study design and enough appropriately labeled observations to estimate performance with uncertainty. A small convenience sample or a few demonstrations is not sufficient.
- Final timing closure at the intended clock, plus completed power analysis or bench power measurements before quoting power or battery life.

## If the intended project is acute stroke-symptom detection

The current MAX30102 + MPU6050 setup cannot detect a stroke in the brain. It measures peripheral pulse and wrist motion; it does not measure brain blood flow or image the brain. A feasible student-project scope is an **acute stroke-symptom recognition and escalation prototype** that prompts a person or caregiver through a validated symptom checklist. It must not delay emergency care or claim to rule out stroke. Sudden arm weakness/drift is one recognized warning sign; any positive warning sign should trigger an urgent-care instruction rather than a “low risk” result. See the [American Stroke Association warning-sign guidance](https://www.stroke.org/en/about-stroke/stroke-symptoms) and the [2026 AHA/ASA acute ischemic stroke guideline overview](https://professional.heart.org/en/science-news/2026-guideline-for-the-early-management-of-patients-with-acute-ischemic-stroke).

### Practical development path

1. **Choose the target.** For a final-year demonstrator, target recognition of possible acute symptoms, not prediction of a future stroke. Future-risk prediction is a separate clinical-modeling problem and would require validated risk factors, longitudinal outcomes, and a large, representative cohort.
2. **Implement a FAST/BE-FAST prompt flow.** At minimum capture face droop, arm weakness/drift, speech difficulty, and symptom onset time. Add balance and vision questions only if the team can implement and validate those checks. The current sensor may support a prompted arm-motion experiment, but it cannot assess face or speech.
3. **Make the sensor roles explicit.** If arm sensing is retained, use a standardized prompted bilateral arm-raise test and measure both arms with synchronized sensors, or clearly document the limits of sequential measurements. Integrate and verify `arm_drift_test`; it is currently disconnected from the overall result. Keep PPG irregularity as a separate optional pulse observation. PPG alone cannot diagnose AF; AF diagnosis requires ECG confirmation under current guidelines. [2024 ESC AF guideline](https://academic.oup.com/eurheartj/article/45/36/3314/7738779).
4. **Use a safe output state machine.** Show “possible warning sign — seek emergency assessment” when a symptom is reported or detected. Do not show “LOW stroke risk,” do not wait for PPG confirmation, and do not let an absent sensor event suppress a user-reported symptom. Include “this prototype cannot diagnose or rule out stroke.”
5. **Fix engineering readiness before adding detection logic.** The available Quartus timing report gives an Fmax of 12.06 MHz against a 50 MHz clock constraint, with -62.904 ns worst slow-corner setup slack. Resolve and remeasure timing, then capture synchronized sensor logs and verify the full alert path on the board.
6. **Validate in stages.** First measure arm-angle repeatability and false detections on scripted, non-clinical bench movements. Then, only with ethics approval and clinical supervision, compare the prototype with clinician assessment in a prespecified study that includes stroke and non-stroke presentations. Report sensitivity, specificity, false-positive rate, confidence intervals, missing-data rate, and subgroup performance. Do not use a few healthy volunteers or a clinician consultation as clinical validation.

If the project instead aims to estimate **future stroke risk**, do not relabel the current pulse/tilt score. That scope needs a clinically specified risk model and appropriate longitudinal validation; a normal PPG reading or absence of arm drift is not evidence of low future risk.

