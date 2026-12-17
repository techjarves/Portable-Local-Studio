// Arabic (Saudi) strings for this screen. Keys are the exact English text passed to t().
export default {
  // Home / empty state
  "What should we make today?": "هلا والله! وش في بالك اليوم؟",
  "Ask anything": "اسأل اللي تبي",
  "Select a model to start chatting": "اختر موديل عشان نبدأ السوالف",
  "Write a professional email to reschedule a meeting": "اكتب إيميل رسمي لتأجيل اجتماع",
  "Explain how transformers work in simple terms": "اشرح لي كيف تشتغل الـ transformers بكلام بسيط",
  "Create an image": "ولّد صورة",
  "Transcribe a recording": "فرّغ تسجيل صوتي",
  "Turn text into speech": "حوّل النص لصوت",

  // Loading
  "Starting llama.cpp and loading the weights into memory. This can take up to 30 seconds depending on model size and hardware.":
    "قاعدين نشغّل llama.cpp ونحمّل الموديل في الذاكرة. ممكن ياخذ لين 30 ثانية حسب حجم الموديل وجهازك، طوّل بالك شوي.",

  // Composer
  "Message": "الرسالة",
  "Remove {name}": "شيل {name}",
  "Attach files": "أرفق ملفات",
  "Attach files (text/code) or images (vision models only)": "أرفق ملفات (نصوص/كود) أو صور (لموديلات الرؤية بس)",
  "Load a model to attach files": "شغّل موديل عشان ترفق ملفات",
  "Web": "الويب",
  "Enable web search": "شغّل البحث في الويب",
  "Disable web search": "وقّف البحث في الويب",
  "Think": "فكّر",
  "Enable DeepThink reasoning": "شغّل التفكير العميق DeepThink",
  "Disable DeepThink reasoning": "وقّف التفكير العميق DeepThink",
  "Select model": "اختر موديل",
  "Choose a text model to load": "اختر موديل نصوص تبي تشغّله",
  "Text models": "موديلات النصوص",
  "No models yet. Download one in Models": "ما فيه موديلات للحين. نزّل واحد من صفحة الموديلات",
  "Unload model": "طفّ الموديل",
  "Send message": "أرسل",

  // Thread
  "Context used: {used} / {max} tokens": "المستخدم من السياق: {used} / {max} توكن",
  "Context used: {percent}%": "المستخدم من السياق: {percent}%",
  "Clear this chat": "امسح هالمحادثة",
  "You said:": "قلت:",
  "Assistant said:": "المساعد قال:",
  "Attached image": "صورة مرفقة",
  "Sources": "المصادر",
  "Response reached the token limit. Ask \"continue\" or switch Max Response Tokens to Manual for a larger cap.":
    "الرد وصل الحد الأقصى من التوكنز. اكتب \"كمّل\" أو حوّل أقصى توكنز للرد إلى يدوي عشان تكبّر الحد.",
  "Searching the web…": "أدوّر لك في الويب…",
  "Reading the image…": "أقرا الصورة…",
  "Thinking…": "أفكّر…",
  "Thinking...": "أفكّر…",
  "Thinking... ({secs}s)": "أفكّر… ({secs} ث)",
  "Thought process": "طريقة التفكير",
  "Thought process ({secs}s)": "طريقة التفكير ({secs} ث)",
  "{rate} tok/s": "{rate} توكن/ث",
  "{count} tokens · {time}": "{count} توكن · {time}",
  "Sent Image": "صورة مرسلة",
  "Sent File": "ملف مرسل",

  // Alerts and confirms
  "Vision Model Required": "تحتاج موديل رؤية",
  "To attach images, please select and load a multimodal/vision model with an mmproj file.":
    "عشان ترفق صور، اختر وشغّل موديل رؤية (multimodal) معه ملف mmproj.",
  "Image Error": "مشكلة في الصورة",
  "Could not read {name}": "ما قدرنا نقرا {name}",
  "Could not decode {name}": "ما قدرنا نفتح الصورة {name}",
  "PDF Error": "مشكلة في ملف PDF",
  "\"{name}\" has no extractable text (it may be a scanned image). Export the pages as images and attach those to a vision model instead.":
    "\"{name}\" ما فيه نص نقدر نطلعه (يمكن صفحات مصوّرة). صدّر الصفحات كصور وأرفقها لموديل رؤية بدالها.",
  "Unsupported File": "الملف غير مدعوم",
  "File \"{name}\" is not supported. Please select an image (JPEG, PNG, WEBP), a PDF, or a text/code file.":
    "الملف \"{name}\" غير مدعوم. اختر صورة (JPEG, PNG, WEBP) أو PDF أو ملف نص/كود.",
  "Reload With DeepThink?": "نعيد التشغيل مع DeepThink؟",
  "Reload Without DeepThink?": "نعيد التشغيل بدون DeepThink؟",
  "Changing DeepThink requires reloading the text model before it affects new replies. Reload now, or skip and keep the currently loaded model as-is?":
    "تغيير DeepThink يبي إعادة تشغيل موديل النصوص عشان يأثر على الردود الجاية. نعيد التشغيل الحين، ولا نخلي الموديل الحالي على وضعه؟",
  "Reload": "أعد التشغيل",
  "Skip": "تخطّ",
  "Text Model Reload Failed": "ما زبطت إعادة تشغيل موديل النصوص",
  "Unload the image model?": "نطفي موديل الصور؟",
  "{imageModel} is loaded for images. Only one large model can run at a time, so it will be unloaded to load {textModel}. You can load it again from Images later.":
    "{imageModel} شغّال للصور. ما يقدر يشتغل إلا موديل كبير واحد بنفس الوقت، فبنطفيه عشان نشغّل {textModel}. تقدر تشغّله مرة ثانية من الصور بعدين.",
  "Text Model Load Failed": "ما زبط تشغيل موديل النصوص",
};
