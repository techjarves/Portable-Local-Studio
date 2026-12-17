// Arabic (Saudi) strings for this screen. Keys are the exact English text passed to t().
// Transcribe screen (SpeechTranscriber.jsx). Strings shared with the Voice screen live here too.
export default {
  // Page and status
  "Transcript text": "نص التفريغ",
  "Ready": "جاهز",
  "Installed": "متثبّت",
  "Backend missing": "المحرك مو متثبّت",
  "Runtime": "المشغّل",
  "Runtime options": "إعدادات المشغّل",
  "Threads": "عدد الخيوط",
  "Auto (GPU if installed)": "تلقائي (GPU إذا موجود)",
  "{name} - installed": "{name} - متثبّت",
  "{name} - missing": "{name} - مو موجود",
  "CPU threads whisper.cpp uses, 1 to 32.": "كم خيط CPU يستخدم whisper.cpp، من 1 إلى 32.",
  "Load with these settings": "شغّل بهالإعدادات",
  "Stop runtime": "وقّف المشغّل",
  "Refresh": "حدّث",
  "Unload model": "طفّ الموديل",

  // Model picker
  "Choose a Whisper model": "اختر موديل Whisper",
  "No Whisper models": "ما فيه موديلات Whisper",
  "Whisper models": "موديلات Whisper",
  "No models yet. Download one in Models, Speech models.": "ما عندك موديلات للحين. نزّل واحد من الموديلات، قسم موديلات الكلام.",
  "Download a Whisper model in Models, Speech models, to start transcribing.": "نزّل موديل Whisper من الموديلات، قسم موديلات الكلام، وابدأ تفريغ الصوت.",
  "The whisper.cpp backend is not installed. Install it in Models, then refresh.": "محرك whisper.cpp مو متثبّت. ثبّته من الموديلات وبعدين حدّث.",

  // Recording and upload
  "Record or drop an audio file": "سجّل أو اسحب ملف صوت هنا",
  "Start recording": "ابدأ التسجيل",
  "Stop recording": "وقّف التسجيل",
  "Recording": "يسجّل",
  "Drop to add this audio": "فكّه هنا عشان نضيف الصوت",
  "Record, or drop an audio file": "سجّل، أو اسحب ملف صوت هنا",
  "WAV, MP3, M4A, OGG, FLAC or WebM. Audio is converted to 16 kHz mono on this device.": "WAV أو MP3 أو M4A أو OGG أو FLAC أو WebM. نحوّل الصوت إلى 16 kHz mono على جهازك نفسه.",
  "Converting audio": "قاعد يحوّل الصوت…",
  "Upload audio": "ارفع صوت",
  "Remove audio": "شيل الصوت",
  "Could not decode \"{name}\". Supported formats are the ones your browser can play, such as WAV, MP3, M4A, OGG, WebM and FLAC.": "ما قدرنا نقرأ \"{name}\". الصيغ المدعومة هي اللي يشغّلها متصفحك، مثل WAV و MP3 و M4A و OGG و WebM و FLAC.",

  // Language and translation
  "This model only understands English": "هالموديل يفهم إنجليزي بس",
  "Spoken language": "لغة الكلام",
  "Translate to English": "ترجم للإنجليزي",
  "Auto-detect": "يكتشفها تلقائي",
  "English": "الإنجليزية",
  "Spanish": "الإسبانية",
  "French": "الفرنسية",
  "German": "الألمانية",
  "Italian": "الإيطالية",
  "Portuguese": "البرتغالية",
  "Hindi": "الهندية",
  "Japanese": "اليابانية",
  "Korean": "الكورية",
  "Chinese": "الصينية",

  // Transcribing
  "Transcribing locally": "قاعد يفرّغ على جهازك…",
  "Transcribe again": "فرّغ مرة ثانية",
  "Show timestamps": "اعرض التوقيت",
  "This transcript has no timestamps": "هالتفريغ ما فيه توقيت",
  "Timestamps": "التوقيت",
  "Copy transcript": "انسخ النص",
  "No speech was found in this audio.": "ما لقينا كلام في هالصوت.",

  // Alerts
  "Speech status failed": "ما قدرنا نجيب حالة تفريغ الصوت",
  "Speech model did not load": "موديل الكلام ما اشتغل",
  "Could not stop the runtime": "ما قدرنا نوقّف المشغّل",
  "Microphone unavailable": "المايك مو متاح",
  "Unsupported audio": "الصوت هذا مو مدعوم",
  "Foreign language detected": "الكلام بلغة ثانية",
  "The loaded model is English-only and cannot transcribe non-English speech. Download a multilingual Whisper model (for example Whisper Base Multilingual) in Models, load it, and transcribe again.": "الموديل الشغّال يفهم إنجليزي بس وما يقدر يفرّغ كلام بلغة ثانية. نزّل موديل Whisper متعدد اللغات (مثل Whisper Base Multilingual) من الموديلات، شغّله، وفرّغ مرة ثانية.",
  "Transcription failed": "التفريغ ما زبط",
  "Could not copy": "ما قدرنا ننسخ",
};
