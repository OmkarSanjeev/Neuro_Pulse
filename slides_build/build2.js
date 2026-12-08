const pptxgen = require('pptxgenjs');
const pres = new pptxgen();
pres.layout = 'LAYOUT_WIDE';
pres.title = 'NeuroPulse – Paper Presentation';
const NAVY='122A4A', TEAL='009196', INK='232D37', BLUE='1F69AA', MUTED='5F6C78', RULE='DCE6EE', LIGHT='F1F6FA', CORAL='C8452B', PALE='E6EEF4', AQUA='A5E1E1';
const F='Times New Roman';
const FOOT='DEPARTMENT OF ELECTRONICS & COMMUNICATION ENGINEERING | BEC BAGALKOTE';

pres.defineSlideMaster({ title:'CONTENT', background:{color:'FFFFFF'}, objects:[
  {rect:{x:0,y:0,w:13.333,h:0.16,fill:{color:TEAL},line:{color:TEAL,width:0}}},
  {rect:{x:0.65,y:7.06,w:12.0,h:0.015,fill:{color:RULE},line:{color:RULE,width:0}}},
  {text:{text:FOOT,options:{x:0.65,y:7.1,w:10.5,h:0.3,fontFace:F,fontSize:11,color:MUTED,margin:0}}}],
  slideNumber:{x:11.9,y:7.1,w:0.75,h:0.3,fontFace:F,fontSize:12,color:MUTED,align:'right'} });
pres.defineSlideMaster({ title:'TITLE', background:{color:NAVY}, objects:[
  {rect:{x:0,y:0,w:0.22,h:7.5,fill:{color:TEAL},line:{color:TEAL,width:0}}}] });
pres.defineSlideMaster({ title:'END', background:{color:NAVY} });

const T=(s,t)=>s.addText(t,{x:0.65,y:0.35,w:12.0,h:0.7,fontFace:F,fontSize:32,bold:true,color:NAVY,align:'center',valign:'middle',margin:0,isTextBox:true});
const cap=(s,t,x,y,w,al='center')=>s.addText(t,{x,y,w,h:0.32,fontFace:F,fontSize:14,italic:true,color:BLUE,align:al,margin:0,valign:'top',isTextBox:true});
const H=(t)=>({text:t,options:{bold:true,color:TEAL,fontSize:20,breakLine:true,paraSpaceBefore:6}});
const B=(t,last=false,sz=18)=>({text:t,options:{bullet:{indent:18},fontSize:sz,color:INK,breakLine:!last}});

// 1 Title
{ const s=pres.addSlide({masterName:'TITLE'});
  s.addImage({path:'img/logo.jpg',x:6.59,y:0,w:0.86,h:1.02});
  s.addText([{text:'BVV Sangha’s',options:{breakLine:true,fontSize:20}},{text:'BASAVESHWAR ENGINEERING COLLEGE, BAGALKOTE',options:{breakLine:true,fontSize:20}},{text:'DEPARTMENT OF ELECTRONICS AND COMMUNICATION ENGINEERING',options:{fontSize:18}}],
    {x:1.2,y:1.05,w:11.4,h:1.1,fontFace:F,bold:true,color:'FFFFFF',align:'center',margin:0,valign:'top',isTextBox:true});
  s.addText('NeuroPulse: An FPGA Prototype for PPG Pulse-Rhythm Screening with Accelerometer-Referenced Motion Cancellation',
    {x:0.94,y:2.45,w:11.6,h:1.8,fontFace:F,fontSize:36,bold:true,color:'FFFFFF',margin:0,valign:'middle',isTextBox:true});
  s.addText([{text:'Presented by:',options:{bold:true,breakLine:true}},
    {text:'Sachin Krishna Pawar (2BA23EC088)',options:{breakLine:true}},
    {text:'Shweta Mahaveer Bhanvi (2BA23EC107)',options:{breakLine:true}},
    {text:'Sanjeev Omkar Prasanna (2BA23EC095)',options:{breakLine:true}},
    {text:'Guide: Prof. M. C. Aralimarad, Assistant Professor, Dept. of ECE',options:{breakLine:true}},
    {text:'Basaveshwar Engineering College, Bagalkote',options:{}}],
    {x:0.98,y:4.55,w:11.5,h:2.5,fontFace:F,fontSize:20,color:PALE,margin:0,valign:'top',paraSpaceAfter:5,isTextBox:true});
  s.addNotes('Good morning. We are the NeuroPulse project team from the Department of ECE, Basaveshwar Engineering College. Our paper presents NeuroPulse, an FPGA prototype that processes a PPG pulse signal with accelerometer-referenced motion cancellation and an integrated arm-drift test. I am introducing the team and our guide, Prof. M. C. Aralimarad. (about 20 s)');
}
// 2 Intro
{ const s=pres.addSlide({masterName:'CONTENT'}); T(s,'1. Introduction & Problem Statement');
  s.addText([H('Background'),
    B('Stroke outcome depends on how early warning signs are noticed.'),
    B('Atrial fibrillation (AF), an irregular pulse, raises stroke risk [1].'),
    B('Weakness in one arm is a warning sign in the FAST test [2].'),
    H('Problem'),
    B('Pulse sensors on the wrist are easily disturbed by motion.'),
    B('Pulse and arm drift need different actions, so both should be checked and reported separately.'),
    H('Why it matters'),
    B('Irregular pulse: get medical review and ECG confirmation.'),
    B('New arm drift: call emergency services immediately.'),
    H('Aim'),
    B('A low-cost, non-diagnostic FPGA prototype that screens pulse irregularity and arm drift.',true)],
    {x:0.85,y:1.2,w:7.4,h:5.75,fontFace:F,valign:'top',margin:0,paraSpaceAfter:2,isTextBox:true});
  s.addImage({path:'img/problem.png',x:8.35,y:1.5,w:4.3,h:3.993});
  cap(s,'Fig. 1  The two indicators screened by NeuroPulse',8.35,5.6,4.3);
  s.addNotes('Stroke outcome depends on how early warning signs are noticed. Atrial fibrillation, an irregular pulse, raises stroke risk, and weakness in one arm is part of the FAST test. The two signs need different actions: an irregular pulse calls for medical review and ECG confirmation, while new arm drift calls for emergency services at once. Pulse sensors on the wrist are also easily disturbed by motion. Our aim is a low-cost, non-diagnostic FPGA prototype that screens both. (about 1 min)');
}
// 3 Objectives & Lit
{ const s=pres.addSlide({masterName:'CONTENT'}); T(s,'2. Objectives & Literature Review');
  s.addText([
    {text:'O1  ',options:{bold:true,color:TEAL}},{text:'Build the pulse-rhythm chain in Verilog on the DE2-115 FPGA.',options:{breakLine:true}},
    {text:'O2  ',options:{bold:true,color:TEAL}},{text:'Remove motion noise from the pulse signal using an accelerometer.',options:{breakLine:true}},
    {text:'O3  ',options:{bold:true,color:TEAL}},{text:'Add an arm-drift check and test the irregular-pulse rule on synthetic data.',options:{}}],
    {x:0.85,y:1.15,w:11.8,h:1.25,fontFace:F,fontSize:19,color:INK,margin:0,valign:'top',paraSpaceAfter:3,isTextBox:true});
  const h=(t)=>({text:t,options:{bold:true,color:'FFFFFF',fill:{color:NAVY},fontFace:F,fontSize:16}});
  const c=(t,o={})=>({text:t,options:Object.assign({fontFace:F,fontSize:15,color:INK},o)});
  const hl={fill:{color:'D6EFEF'},bold:true};
  s.addTable([[h('Related work'),h('What they did'),h('What they found'),h('What is missing')],
   [c('Dash et al., 2009 [4]'),c('Checked how unevenly heartbeats are spaced to detect AF'),c('AF found correctly about 94–95 % of the time'),c('No motion handling, no arm test')],
   [c('Park et al., 2023 [5]'),c('Removed motion noise from pulse using a second light colour'),c('Heart-rate error fell from 9.8 to 1.5 BPM'),c('Extra sensor needed; no irregular-pulse check')],
   [c('Shin et al., 2012 [6]'),c('Measured arm drift with a handheld motion sensor'),c('Patients drifted 26.8°; healthy people −1.7°'),c('Arm only; no pulse check')],
   [c('Perez et al., 2019 [3]'),c('Smartwatch alerts on irregular pulse, tested on many people'),c('Works at large scale'),c('Pulse only; no arm test')],
   [c('NeuroPulse (this work)',hl),c('Pulse check, motion cancelling and arm check on one FPGA',hl),c('Working bench prototype',hl),c('Not yet tested on volunteers',hl)]],
   {x:0.65,y:2.45,w:12.0,colW:[2.5,4.1,3.0,2.4],rowH:[0.4,0.7,0.7,0.6,0.7,0.7],border:{type:'solid',color:'B9C7D4',pt:0.75},valign:'middle',margin:[0.03,0.1,0.03,0.1]});
  s.addText([{text:'Gap: ',options:{bold:true}},{text:'earlier works handle pulse, motion noise or arm drift separately; here all three are combined in one FPGA design.'}],
    {x:0.85,y:6.35,w:11.8,h:0.65,fontFace:F,fontSize:18,color:NAVY,margin:0,valign:'top',isTextBox:true});
  s.addNotes('Our three objectives: build the pulse chain in Verilog on the FPGA, remove motion noise using an accelerometer, and add an arm-drift check. In simple words, the related work: Dash and co-workers detected AF by checking how unevenly heartbeats are spaced, about 94 percent correct. Park and co-workers removed motion noise from a pulse signal using a second light colour, cutting error from 9.8 to 1.5 BPM. Shin and co-workers measured arm drift with a handheld sensor: patients drifted nearly 27 degrees, healthy people almost none. Perez and co-workers showed smartwatch irregular-pulse alerts work at large scale. Each handles one part. We combine pulse, motion cancelling and arm check on one FPGA. The survey is selective and we claim no priority. (about 1 min 30 s)');
}
// 4 Method
{ const s=pres.addSlide({masterName:'CONTENT'}); T(s,'3. Proposed Methodology / System Design');
  const st=[['Sensing','The FPGA reads a pulse sensor (MAX30102 [7]) and motion sensors (MPU6050 [8]) over one shared I²C bus.'],
   ['Cleaning','Slow baseline drift is removed and the signal is converted into fixed-point numbers.'],
   ['Motion cancellation','The accelerometer tells an adaptive filter how the arm is moving, and the filter subtracts that motion from the pulse signal [9], [10].'],
   ['Pulse rhythm','Beats are detected to get beat-to-beat intervals and heart rate. If many of the last eight intervals change by 20 % or more, the risk rises to Moderate or High.'],
   ['Arm tilt and output','A CORDIC unit finds arm tilt. Results appear on the LCD and LEDs and are sent over BLE to a dashboard.']];
  st.forEach((t,i)=>{ const y=1.2+i*1.15;
    s.addShape(pres.ShapeType.ellipse,{x:0.7,y:y+0.2,w:0.55,h:0.55,fill:{color:TEAL},line:{color:TEAL}});
    s.addText(String(i+1),{x:0.7,y:y+0.2,w:0.55,h:0.55,align:'center',valign:'middle',fontFace:F,fontSize:20,bold:true,color:'FFFFFF',margin:0,isTextBox:true});
    s.addText([{text:t[0],options:{bold:true,color:NAVY,fontSize:19,breakLine:true}},{text:t[1],options:{color:INK,fontSize:16}}],
      {x:1.45,y:y,w:6.7,h:1.08,fontFace:F,margin:0,valign:'middle',isTextBox:true}); });
  s.addImage({path:'img/arch.png',x:8.55,y:1.2,w:4.2,h:4.78});
  cap(s,'Fig. 2  System architecture. Dashed blocks are proposals.',8.4,6.05,4.5);
  s.addNotes('This is the key technical slide, in simple steps. One: the FPGA reads a pulse sensor and motion sensors over a shared I2C bus. Two: the signal is cleaned of slow drift and converted into fixed-point numbers. Three: an adaptive filter uses the accelerometer as a motion reference and subtracts that motion from the pulse. Four: beats give intervals and heart rate; if many of the last eight intervals change by 20 percent or more, the risk rises to Moderate, and at 45 percent to High. Five: a CORDIC unit finds arm tilt and results go to the LCD, LEDs and a BLE dashboard. In the diagram, dashed blocks are proposals, not yet in the build. (about 1 min 30 s)');
}
// 5 Implementation
{ const s=pres.addSlide({masterName:'CONTENT'}); T(s,'4. Implementation & Experimental Setup');
  s.addText([H('Hardware'),B('DE2-115 FPGA (Cyclone IV, 50 MHz)',false,17),B('MAX30102 pulse sensor [7]',false,17),B('Two MPU6050 motion sensors [8]',false,17),B('ESP32 bridges UART to BLE',false,17),
    H('Software and testing'),B('Verilog in Quartus Prime, ModelSim simulation',false,17),B('Python models on synthetic signals',false,17),B('Live LCD and BLE dashboard readings',true,17)],
    {x:0.85,y:1.1,w:6.0,h:3.1,fontFace:F,valign:'top',margin:0,paraSpaceAfter:1,isTextBox:true});
  s.addImage({path:'img/board.png',x:7.1,y:1.15,w:5.15,h:2.654});
  cap(s,'Fig. 3  DE2-115 board running the design, with LCD reading (83 BPM)',6.6,3.85,6.15);
  s.addImage({path:'img/wiring_esp32.png',x:0.95,y:4.25,w:11.4,h:2.47});
  cap(s,'Fig. 4  Pin-to-pin wiring of the DE2-115 with the MAX30102, two MPU6050 sensors and ESP32',0.65,6.7,12.0);
  s.addNotes('The core is the DE2-115 board at 50 MHz. The photo shows it running, with the LCD reading 83 BPM. Fig. 4 is the wiring: the FPGA GPIO header connects over one shared I2C bus to the MAX30102 pulse sensor at address 0x57 and two MPU6050 sensors at 0x68 and 0x69, set by tying AD0 low or high. UART from the FPGA goes to an ESP32, which sends data over BLE to a browser dashboard. Tools are Quartus Prime, ModelSim and Python models. Testing was by simulation, synthetic signals, and live readings on the breadboard. (about 1 min)');
}
// 6 Results 1
{ const s=pres.addSlide({masterName:'CONTENT'}); T(s,'5. Results & Discussion: Motion Cancellation');
  s.addImage({path:'img/fig4.png',x:0.85,y:1.15,w:4.75,h:5.59});
  cap(s,'Fig. 5  (a) Filter output vs true pulse. (b) SNR vs reference size.',0.65,6.72,5.2);
  s.addShape(pres.ShapeType.roundRect,{x:6.2,y:1.2,w:6.45,h:1.45,fill:{color:LIGHT},line:{color:RULE,width:1},rectRadius:0.1});
  s.addText([{text:'10.5 → 1.4 BPM',options:{bold:true,color:CORAL,fontSize:36,breakLine:true}},{text:'heart-rate error without and with the filter',options:{color:INK,fontSize:18}}],
    {x:6.4,y:1.25,w:6.1,h:1.35,fontFace:F,margin:0,valign:'middle',isTextBox:true});
  s.addText([H('What the results show'),
    B('With strong motion, the raw pulse signal is badly corrupted (Fig. 5a).'),
    B('The filter output follows the true pulse closely.'),
    B('The filter works when the motion reference is correctly scaled (Fig. 5b).'),
    H('Limitations'),
    B('A plain fixed-step filter fails when the reference is large; the normalised filter stays stable.'),
    B('Tested on synthetic signals only, not on volunteers.',true)],
    {x:6.2,y:2.85,w:6.45,h:4.1,fontFace:F,valign:'top',margin:0,paraSpaceAfter:2,isTextBox:true});
  s.addNotes('Fig. 5a shows a synthetic pulse with strong motion added: the grey input is badly corrupted, but the black filter output follows the dashed true pulse. In numbers, heart-rate error falls from 10.5 to 1.4 BPM. Fig. 5b shows the catch: the plain fixed-step filter works only while the motion reference is small; from about 6 units it diverges, while the normalised filter stays stable. These are software studies on synthetic signals, not clinical data. (about 1 min)');
}
// 7 Results 2
{ const s=pres.addSlide({masterName:'CONTENT'}); T(s,'5. Results & Discussion: Hardware & Rhythm Rule');
  s.addImage({path:'img/dash.png',x:0.85,y:1.15,w:6.2,h:2.766});
  cap(s,'Fig. 6  BLE dashboard capture: 90 BPM, irregularity 0.0 %, risk LOW',0.65,3.95,6.6);
  const stats=[['5,203','logic elements (5 %)'],['60 MHz','Fmax, 50 MHz met'],['329.55 mW','power (rough estimate)']];
  stats.forEach((t,i)=>{ const x=0.85+i*2.12;
    s.addShape(pres.ShapeType.roundRect,{x,y:4.5,w:1.96,h:1.6,fill:{color:LIGHT},line:{color:RULE,width:1},rectRadius:0.1});
    s.addText([{text:t[0],options:{bold:true,color:NAVY,fontSize:22,breakLine:true}},{text:t[1],options:{color:INK,fontSize:15}}],
      {x:x+0.05,y:4.55,w:1.86,h:1.5,fontFace:F,align:'center',valign:'middle',margin:0,isTextBox:true}); });
  cap(s,'Quartus compilation results (EP4CE115)',0.85,6.2,6.2,'left');
  s.addText([H('Hardware'),
    B('Simulation: 800 ms gives 75 BPM and 1000 ms gives 60 BPM, as expected.'),
    B('Board LCD shows 83 BPM; dashboard shows 90 BPM, LOW risk.'),
    H('Irregular-pulse rule (synthetic)'),
    B('Regular rhythm: never flagged.'),
    B('AF-like rhythm: flagged 77–98 % of the time.'),
    B('Extra beats alone: flagged 18 %, a limitation.'),
    H('Limitations'),
    B('No reference device used, so accuracy is unknown.',true)],
    {x:7.4,y:1.15,w:5.3,h:5.85,fontFace:F,valign:'top',margin:0,paraSpaceAfter:1,isTextBox:true});
  s.addNotes('On hardware: simulation gives exactly 75 BPM for an 800 millisecond interval and 60 BPM for 1000 milliseconds. The board LCD showed 83 BPM and the dashboard in Fig. 6 shows 90 BPM, 0.0 percent irregularity and LOW risk. This shows data flows from FPGA to browser, but with no reference device accuracy is unknown. Quartus reports 5,203 logic elements, about 5 percent of the device, timing met with Fmax 60 MHz against the 50 MHz clock, and a rough power estimate of 329.55 milliwatts. On synthetic rhythms the rule never flagged regular rhythm, flagged AF-like rhythm 77 to 98 percent of the time, but also flagged extra beats alone 18 percent of the time. An entropy baseline did better; the rule is cheap, not better. The arm-drift test was only checked informally. (about 1 min 30 s)');
}
// 8 Conclusion
{ const s=pres.addSlide({masterName:'CONTENT'}); T(s,'6. Conclusion & Future Scope');
  s.addText([H('Conclusion'),
    B('Pulse-rhythm chain and arm-drift test run on one FPGA, using about 5 % of the device.',false,17),
    B('Motion cancelling cut heart-rate error from 10.5 to 1.4 BPM on synthetic data.',false,17),
    B('Wrist-band version built with sensors on both wrists.',false,17),
    H('Future scope'),
    B('Volunteer trial against ECG with ethical approval.',false,17),
    B('Calibrate the arm test; add a “not assessed” output.',true,17)],
    {x:0.85,y:1.1,w:7.0,h:3.8,fontFace:F,valign:'top',margin:0,paraSpaceAfter:2,isTextBox:true});
  s.addImage({path:'img/wrist.png',x:8.3,y:1.15,w:4.4,h:3.267});
  cap(s,'Fig. 7  Wrist-band implementation',8.3,4.45,4.4);
  s.addShape(pres.ShapeType.roundRect,{x:0.65,y:5.0,w:12.0,h:1.95,fill:{color:'E3F4F4'},line:{color:TEAL,width:2},rectRadius:0.12});
  s.addImage({path:'img/doctor.jpg',x:0.8,y:5.12,w:2.3,h:1.725});
  s.addText([{text:'Expert insight: Dr. Naveen Masaraddi, Neurologist, HSK Hospital, Bagalkot',options:{bold:true,color:NAVY,fontSize:19,breakLine:true}},
    {text:'Confirmed that AF-type irregular pulse and the arm-drift (FAST) test are meaningful, complementary stroke indicators. This is an expert opinion, not a clinical trial.',options:{color:INK,fontSize:17}}],
    {x:3.5,y:5.1,w:9.0,h:1.75,fontFace:F,margin:0,valign:'middle',isTextBox:true});
  s.addNotes('To conclude: the pulse-rhythm chain and arm-drift test run on one FPGA using about 5 percent of the device, and motion cancelling cut heart-rate error from 10.5 to 1.4 BPM on synthetic data. The wrist-band version is built, with the pulse sensor and first motion sensor on the left wrist and the second motion sensor on the right. We discussed the work with a neurologist, Dr. Naveen Masaraddi at HSK Hospital, Bagalkot, who confirmed that irregular pulse and arm drift are meaningful, complementary indicators; this is an expert opinion, not a clinical trial. Future work: a volunteer trial against ECG with ethical approval, and calibrating the arm test with a not-assessed output. NeuroPulse is a non-diagnostic academic prototype. (about 1 min)');
}
// 9 References
{ const s=pres.addSlide({masterName:'CONTENT'}); T(s,'References');
  const refs=[
  'P. A. Wolf, R. D. Abbott, and W. B. Kannel, “Atrial fibrillation as an independent risk factor for stroke: The Framingham Study,” Stroke, vol. 22, no. 8, pp. 983–988, Aug. 1991.',
  'R. U. Kothari et al., “Cincinnati Prehospital Stroke Scale: Reproducibility and validity,” Ann. Emerg. Med., vol. 33, no. 4, pp. 373–378, Apr. 1999.',
  'M. V. Perez et al., “Large-scale assessment of a smartwatch to identify atrial fibrillation,” N. Engl. J. Med., vol. 381, no. 20, pp. 1909–1917, Nov. 2019.',
  'S. Dash, K. H. Chon, S. Lu, and E. A. Raeder, “Automatic real-time detection of atrial fibrillation,” Ann. Biomed. Eng., vol. 37, no. 9, pp. 1701–1709, 2009, doi: 10.1007/s10439-009-9740-z.',
  'P. Park, W. Lee, and S. H. Cho, “An adaptive filter based motion artifact cancellation technique using multi-wavelength PPG for accurate HR estimation,” IEEE Trans. Biomed. Circuits Syst., vol. 17, no. 5, pp. 1074–1083, 2023, doi: 10.1109/TBCAS.2023.3315297.',
  'S. Shin et al., “An objective pronator drift test application (iPronator) using handheld device,” PLoS ONE, vol. 7, no. 7, Art. no. e41544, 2012, doi: 10.1371/journal.pone.0041544.',
  'Maxim Integrated, “MAX30102: High-sensitivity pulse oximeter and heart-rate sensor for wearable health,” datasheet.',
  'InvenSense, “MPU-6000 and MPU-6050 product specification,” Rev. 3.4, Aug. 2013.',
  'B. Widrow et al., “Adaptive noise cancelling: Principles and applications,” Proc. IEEE, vol. 63, no. 12, pp. 1692–1716, Dec. 1975.',
  'S. Haykin, Adaptive Filter Theory, 5th ed. Upper Saddle River, NJ, USA: Pearson, 2014.'];
  s.addText(refs.map((r,i)=>({text:r,options:{breakLine:i<refs.length-1,bullet:{type:'number',numberType:'arabicParenBoth',style:'arabicPeriod'}}})).map((o,i)=>{o.text='['+(i+1)+'] '+o.text; delete o.options.bullet; return o;}),
    {x:0.85,y:1.15,w:11.8,h:5.85,fontFace:F,fontSize:16,color:INK,margin:0,valign:'top',paraSpaceAfter:5,isTextBox:true});
  s.addNotes('References are in IEEE numbered style. [1] and [2] support the introduction; [3] to [6] the literature review; [7] and [8] the sensor datasheets; [9] and [10] the adaptive-filter background.');
}
// 10 Thank you
{ const s=pres.addSlide({masterName:'END'});
  s.addText('THANK YOU',{x:1,y:2.1,w:11.3,h:1.0,fontFace:F,fontSize:48,bold:true,color:'FFFFFF',align:'center',margin:0,isTextBox:true});
  s.addText('Questions & Answers',{x:1,y:3.25,w:11.3,h:0.7,fontFace:F,fontSize:30,color:AQUA,align:'center',margin:0,isTextBox:true});
  s.addNotes('Thank you. We are happy to take questions (about 2 min). Likely questions: Is it diagnostic? No, it is a non-diagnostic bench prototype. Why an FPGA? Word lengths and cycle timing are explicit and it can precede an ASIC; we do not claim an advantage over a microcontroller. How does the filter help? The accelerometer is a motion reference that is subtracted from the pulse. What is not done? Volunteer validation, threshold calibration, and bit-accurate RTL-Python agreement.');
}
pres.writeFile({fileName:'NeuroPulse_Paper_Presentation_v3.pptx'}).then(()=>console.log('ok'));
