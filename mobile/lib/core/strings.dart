/// Every word the app itself says, in one place. Numbers go in as numbers and
/// come out in Bengali digits.
library;

import '../data/models.dart' show Focus;
import 'bn.dart';

String _n(Object v) => bnDigits(v);

abstract final class S {
  // The app: its name, and what it is for those who don't know the name
  static const appName = 'প্রাত্যহিক';
  static const appLine = 'বিসিএস দৈনিক ব্রিফিং';
  static const appFull = '$appName: $appLine';

  // The four pages
  static const tabToday = 'আজ';
  static const tabPractice = 'অনুশীলনী';
  static const tabArchive = 'আর্কাইভ';
  static const tabMe = 'আমার';

  // Buttons
  static const btnClose = 'বন্ধ করুন';
  static const btnBack = 'ফিরে যান';
  static const btnOk = 'ঠিক আছে';
  static const btnRetry = 'আবার চেষ্টা করুন';
  static const btnShare = 'শেয়ার করুন';
  static const btnSave = 'সংরক্ষণ করুন';
  static const btnUnsave = 'সংরক্ষিত তালিকা থেকে সরান';
  static const btnUndo = 'ফিরিয়ে আনুন';
  static const btnUpdate = 'আপডেট করুন';
  static const btnTurnOn = 'চালু করুন';
  static const btnMore = 'বিস্তারিত দেখুন';

  // Short messages
  static const toastSaved = 'সংরক্ষণ করা হয়েছে';
  static const toastUnsaved = 'সংরক্ষিত তালিকা থেকে সরানো হয়েছে';
  static const toastCopied = 'কপি হয়েছে';

  // Today
  static String todayMeta(int n, int q, int m) => '${_n(n)}টি খবর · ${_n(q)}টি প্রশ্ন · প্রায় ${_n(m)} মিনিট';
  static String todayMetaNoQuiz(int n, int m) => '${_n(n)}টি খবর · প্রায় ${_n(m)} মিনিট';
  static String todayMinutes(int m) => 'প্রায় ${_n(m)} মিনিট';
  static String counts(int n, int q) => q == 0 ? '${_n(n)}টি খবর' : '${_n(n)}টি খবর · ${_n(q)}টি প্রশ্ন';
  static const todayBefore8 = 'আজকের সংখ্যা সকাল ৮টায় আসবে।';
  static const todayBefore8Dhaka = 'আজকের সংখ্যা বাংলাদেশ সময় সকাল ৮টায় আসবে।';
  static const todayArriving = 'আজকের সংখ্যা আসছে। কয়েক মিনিটের মধ্যে এখানেই দেখা যাবে।';
  static const todayLate = 'আজকের সংখ্যা এখনো আসেনি। এলে এখানেই দেখা যাবে।';
  static const todayNone = 'আজ নতুন সংখ্যা প্রকাশিত হয়নি।';
  static String todayShowingOld(String dayMonthOf) => 'নিচে আছে $dayMonthOf সংখ্যা।';
  static String todayOffline(String when) => 'ইন্টারনেট নেই · সর্বশেষ হালনাগাদ $when';
  static const todayOfflineNew = 'ইন্টারনেট নেই। সংযোগ পেলে নতুন সংখ্যা আসবে।';
  static const todaySyncing = 'নতুন সংখ্যা খোঁজা হচ্ছে…';
  static const waiting = 'আনা হচ্ছে…';
  static const todayNothingNew = 'এখন নতুন কিছু নেই।';
  static const todaySmall = 'এই সংখ্যা ছোট। বিসিএসে কাজে লাগার মতো খবর কম পাওয়া গেছে।';
  static const todayPartial = 'এই সংখ্যা আংশিক। কারিগরি কারণে সব খবর দেওয়া যায়নি।';
  static const todayExtra = 'অতিরিক্ত আপডেট';
  static const todayWeekly = 'সাপ্তাহিক রিভিশন';
  static const todayPdf = 'পিডিএফ';
  static const todayNoticesOff = 'নোটিফিকেশন বন্ধ আছে।';
  static const todayEmpty = 'এখনো কোনো সংখ্যা নেই। ইন্টারনেট চালু করে আবার চেষ্টা করুন।';

  // Which exam a story is for
  static const focusPrelims = 'প্রিলি';
  static const focusWritten = 'লিখিত';

  /// Named only when a story isn't for both, as most are.
  static String? onlyFor(Focus focus) => switch (focus) {
    Focus.prelims => 'শুধু $focusPrelims',
    Focus.written => 'শুধু $focusWritten',
    Focus.both => null,
  };

  // A story
  static const storyTextSize = 'লেখার আকার';
  static String storyPublished(String date) => 'প্রকাশ: $date';
  static const storyUndated = 'প্রকাশের তারিখ জানা যায়নি';
  static String storySyllabus(String text) => 'সিলেবাস: $text';
  static const storyExcerptOnly = 'সংক্ষিপ্ত অংশ থেকে তৈরি; পুরো প্রতিবেদন পাওয়া যায়নি।';
  static String storyFollowup(String dayMonth) => 'এ নিয়ে আগের খবর: $dayMonth';
  static const storyReport = 'ভুল চোখে পড়েছে? জানান';
  static const storyNext = 'পরের খবর';

  // A story's parts
  static const secNew = 'নতুন কী';
  static const secWhat = 'কী ঘটেছে';
  static const secPrelims = 'প্রিলির জন্য মনে রাখুন';
  static const secGk = 'প্রাসঙ্গিক সাধারণ জ্ঞান';
  static const secFacts = 'আরও তথ্য';
  static const secFactsOnly = 'প্রতিবেদনের তথ্য';
  static const secWritten = 'লিখিত প্রস্তুতি';
  static String secWrittenSub(int p) => 'সম্ভাব্য প্রশ্ন · ${_n(p)}টি পয়েন্ট';
  static const secQuestion = 'সম্ভাব্য লিখিত প্রশ্ন';
  static const secPoints = 'লিখিত উত্তরের পয়েন্ট';
  static const secBackground = 'পটভূমি';
  static const secClaims = 'বক্তাদের দাবি';
  static const secWhy = 'বিসিএসে কেন গুরুত্বপূর্ণ';
  static const secSources = 'সূত্র';
  static const secOfficial = 'সংশ্লিষ্ট দপ্তরের ওয়েবসাইট';

  // Where a part comes from
  static const noteReport = 'প্রতিবেদন থেকে';
  static const noteClaims = 'কথার সারমর্ম, হুবহু উদ্ধৃতি বা যাচাই করা তথ্য নয়';
  static const noteAi = 'এআই বিশ্লেষণ';
  static const noteGk = 'প্রতিবেদনে নেই, এআইয়ের দেওয়া। পরীক্ষার আগে বইয়ের সঙ্গে মিলিয়ে নিন।';

  /// The same in short, once it has been said in full.
  static const noteGkShort = 'এআইয়ের দেওয়া';
  static const noteBackground = 'প্রতিবেদনে নেই, এআইয়ের দেওয়া সাধারণ প্রেক্ষাপট';
  static const noteQuestion = 'এআইয়ের অনুমান; পরীক্ষায় আসবে, এমন নিশ্চয়তা নেই';
  static const noteOfficial = 'নিজে মিলিয়ে নেওয়ার জন্য দপ্তরের মূল ওয়েবসাইট, এই খবরের পাতা নয়';
  static const noteDisclaimer = 'এই নোট এআই দিয়ে তৈরি, ভুল থাকতে পারে। মনে রাখার আগে মূল প্রতিবেদনে বা দাপ্তরিক সূত্রে মিলিয়ে নিন।';
  static String noteOld(String dayMonthOf) => '$dayMonthOf সংখ্যা। পরে তথ্য বদলে থাকতে পারে।';

  // After the last story
  static const endTitle = 'সব খবর পড়া শেষ';
  static String endSomeLeft(int k) => '${_n(k)}টি খবর এখনো পড়া হয়নি';
  static String endBody(int q) => 'এবার ${_n(q)}টি প্রশ্নের উত্তর দিন।';
  static const endStart = 'অনুশীলনী শুরু করুন';
  static const endDone = 'এই সংখ্যার অনুশীলনী শেষ হয়েছে।';
  static const endNoQuiz = 'এই সংখ্যায় প্রশ্ন নেই। আজকের বৃত্ত ভরাট হয়েছে।';

  // The quiz
  static const quizToday = 'আজকের অনুশীলনী';
  static String quizOfDate(String dayMonthOf) => '$dayMonthOf অনুশীলনী';
  static String quizOfExtra(String dayMonthOf) => '$dayMonthOf অতিরিক্ত অনুশীলনী';
  static String quizMeta(int q) => '${_n(q)}টি প্রশ্ন';
  static const quizNoneHere = 'এই সংখ্যায় প্রশ্ন নেই।';
  static const quizNone = 'এই সংখ্যায় প্রশ্ন নেই। একটি খবর পড়লেই দিনের বৃত্ত ভরাট হবে।';
  static const quizResume = 'বাকিটা শেষ করুন';
  static String quizProgress(int i, int n) => 'প্রশ্ন ${_n(i)}/${_n(n)}';
  static const quizHint = 'একবার বৃত্ত ভরাট করলে উত্তর আর বদলানো যায় না। নিশ্চিত না হলে ফাঁকা রাখুন।';
  static const quizBlank = 'ফাঁকা রাখুন';
  static const quizNext = 'পরের প্রশ্ন';
  static const quizPrev = 'আগের প্রশ্ন';
  static const quizResult = 'ফল দেখুন';
  static const quizRight = 'উত্তর সঠিক হয়েছে';
  static const quizWrong = 'উত্তর ভুল হয়েছে';
  static const quizWasBlank = 'ফাঁকা রেখেছেন';
  static const quizOpen = 'উত্তর দেওয়া হয়নি';
  static String quizAnswerIs(String opt, String text) => 'সঠিক উত্তর: ($opt) $text';
  static const quizExplanation = 'ব্যাখ্যা';
  static const quizFromReport = 'উত্তরটি প্রতিবেদনে আছে';
  static const quizFromGk = 'সাধারণ জ্ঞান, প্রতিবেদনের বাইরে';
  static const quizContext = 'প্রসঙ্গ';
  static const quizOptionRight = 'সঠিক';
  static const quizOptionWrong = 'ভুল';
  static const quizOpenStory = 'খবরটি দেখুন';
  static const quizMade = 'প্রশ্ন ও ব্যাখ্যা এআই দিয়ে তৈরি; এগুলো বিপিএসসির প্রশ্ন নয়।';
  static const quizLeft = 'আপনার উত্তর রাখা আছে। যেখানে থেমেছেন, পরে সেখান থেকেই শুরু করতে পারবেন।';
  static String quizAskedOn(String dayMonthOf) => '$dayMonthOf খবর থেকে';

  // The result
  static const resTitle = 'ফল';
  static String resScore(int n, int r) => '${_n(n)}টির মধ্যে ${_n(r)}টি সঠিক';
  static String resOf(int n) => '${_n(n)} নম্বরের মধ্যে';
  static String resCounts(int r, int w, int b) => 'সঠিক\u00A0${_n(r)} · ভুল\u00A0${_n(w)} · ফাঁকা\u00A0${_n(b)}';
  static String resMark(String mark) => 'প্রিলির নিয়মে নম্বর: $mark';
  static const resRule = 'সঠিক উত্তরে ১, ভুল উত্তরে −০.৫, ফাঁকা থাকলে ০';
  static const resAll = 'সব কটি উত্তর সঠিক হয়েছে।';
  static const resAllOne = 'উত্তর সঠিক হয়েছে।';
  static const resSome = 'ভুল উত্তরের ব্যাখ্যা একবার দেখে নিন।';
  static const resBlank = 'ফাঁকা রাখা প্রশ্নের ব্যাখ্যা একবার দেখে নিন।';
  static const resNone = 'খবর আরেকবার পড়ে আবার উত্তর দিতে পারেন।';
  static const resReview = 'উত্তর মিলিয়ে দেখুন';
  static const resRetake = 'আবার উত্তর দিন';
  static const resRetakeNote = 'প্রথমবারের ফলই হিসাবে থাকবে।';
  static String resFirstWas(int n, int r) => 'প্রথমবার: ${_n(n)}টির মধ্যে ${_n(r)}টি সঠিক';
  static String resFewer(int gone, int n, int r) => 'পরে ${_n(gone)}টি প্রশ্ন বাদ দেওয়া হয়েছে। আগের ফল: ${_n(n)}টির মধ্যে ${_n(r)}টি সঠিক।';
  static const resChanged = 'যে প্রশ্ন পরে যোগ হয়েছে, সেটি হিসাবে ধরা হয়নি।';
  static const resShare = 'ফল শেয়ার করুন';

  // The days in a row
  static const streakTitle = 'ধারাবাহিকতা';
  static String streakNow(int d) => 'টানা ${_n(d)} দিন';
  static const streakFirst = 'প্রথম দিনের বৃত্ত ভরাট হয়েছে।';
  static String streakBest(int d) => 'সর্বোচ্চ টানা ${_n(d)} দিন';
  static const streakZero = 'একটি অনুশীলনী শেষ করলেই টানা দিন গোনা শুরু হবে।';
  static const streakZeroRead = 'একটি খবর পড়লেই টানা দিন গোনা শুরু হবে।';
  static const streakPending = 'আজকের বৃত্ত এখনো ফাঁকা';

  /// Before eight in the morning, while the day before can still be done.
  static const streakPendingLate = 'গতকালের বৃত্ত এখনো ফাঁকা';
  static const streakHowTitle = 'দিন কীভাবে গোনা হয়';
  static const streakHow =
      'দিনে অন্তত একটি অনুশীলনী শেষ করলে সেই দিনের বৃত্ত ভরাট হয়। সংখ্যায় প্রশ্ন না থাকলে একটি খবর পড়লেই হয়। যেদিন নতুন সংখ্যা আসে না, সেদিন বাদ গেলেও ধারাবাহিকতা ভাঙে না। দিন গোনা হয় সকাল ৮টা থেকে পরদিন সকাল ৮টা পর্যন্ত, তাই মাঝরাতে বা ভোরে পড়লেও তা আগের দিনের হিসাবেই থাকে।';

  // Practice
  static const pracDaily = 'দৈনিক';
  static const pracWeekly = 'সাপ্তাহিক';
  static const pracMonthly = 'মাসিক';
  static const pracNew = 'বাকি আছে';
  static String pracPartial(int i, int n) => 'অসমাপ্ত · ${_n(i)}/${_n(n)}';
  static String pracDone(int r, int n) => '${_n(r)}/${_n(n)} সঠিক';
  static const pracDailyEmpty = 'আগের দিনের অনুশীলনী এখানে থাকবে।';
  static String pracLeft(int n) => '${_n(n)}টি বাকি আছে';

  // The week's revision
  static String weeklyMeta(int i, int q, int m) => '${_n(i)}টি খবর · ${_n(q)}টি প্রশ্ন · প্রায় ${_n(m)} মিনিট';
  static const weeklyRead = 'রিভিশন পড়ুন';
  static const weeklyQuiz = 'সাপ্তাহিক অনুশীলনী';
  static String weeklyDays(int d) => '${_n(d)} দিন খবরে ছিল';
  static const weeklyEmpty = 'প্রতি শুক্রবার সপ্তাহের রিভিশন এখানে আসবে।';

  // The month's revision
  static const monthlyRevision = 'মাসিক রিভিশন';
  static String monthlyQuizOf(String monthYear) => 'মাসিক অনুশীলনী · $monthYear';
  static String monthlyFactsMeta(int s, int f) => '${_n(s)}টি খবরের ${_n(f)}টি তথ্য';
  static const monthlyQuiz = 'মাসের সব প্রশ্ন';
  static const monthlyQuizWait = 'মাস শেষ হলে সব প্রশ্ন এখানে একসঙ্গে পাবেন।';
  static const monthlyNote = 'তথ্যগুলো খবর প্রকাশের দিনের; পরে বদলে থাকতে পারে।';
  static String monthlyFetching(int n) => 'এই মাসের ${_n(n)}টি সংখ্যা আনা হচ্ছে…';
  static String monthlyMissing(int n) => 'এই মাসের ${_n(n)}টি সংখ্যা ফোনে নেই।';

  // Archive
  static const archHint = 'খবর, নাম বা তথ্য লিখে খুঁজুন';
  static const archHintShort = 'লিখে খুঁজুন';
  static const archClear = 'লেখা মুছুন';
  static const archAll = 'সব বিষয়';
  static String archOnPhone(int n) => 'ফোনে ${_n(n)}টি সংখ্যা আছে, ইন্টারনেট ছাড়াই পড়া যাবে';
  static String editions(int n) => '${_n(n)}টি সংখ্যা';

  /// For an edition the feed's list names without a headline.
  static String archEdition(String dayMonthOf) => '$dayMonthOf সংখ্যা';
  static const archAway = 'ফোনে নেই, খুললে ইন্টারনেট থেকে আসবে';
  static String archFound(int n) => '${_n(n)}টি খবরে পাওয়া গেছে';
  static String archFoundMore(int n) => '${_n(n)}টির বেশি খবরে পাওয়া গেছে';
  static String archMore(int n) => '${_n(n)}টির বেশি খবর';
  static const archNone = 'কিছু পাওয়া যায়নি';
  static const archNoneHelp = 'অন্য শব্দ বা শুধু একটি শব্দ লিখে দেখুন।';
  static const archNoneLatin = 'বাংলায় লিখে দেখুন।';
  static const archInAll = 'সব বিষয়ে খুঁজুন';
  static const archNoneInSubject = 'এই বিষয়ে এখনো কোনো খবর নেই।';

  // The reader's own page
  static String meQuizzes(int n) => '${_n(n)}টি অনুশীলনী শেষ';
  static String meRight(int a, int r) => '${_n(a)}টি প্রশ্নের মধ্যে ${_n(r)}টির উত্তর সঠিক';
  static const mePrevMonth = 'আগের মাস';
  static const meNextMonth = 'পরের মাস';
  static const meBySubject = 'বিষয় অনুযায়ী';
  static const meBySubjectEmpty = 'কয়েকটি অনুশীলনী শেষ হলে এখানে বিষয় অনুযায়ী ফল দেখা যাবে।';
  static const meSaved = 'সংরক্ষিত';
  static const meSavedStories = 'খবর';
  static const meSavedQuestions = 'প্রশ্ন';
  static const meShowAnswer = 'উত্তর দেখুন';
  static const meSavedEmpty = 'খবর বা প্রশ্ন সংরক্ষণ করলে এখানে পাবেন।';
  static const meSettings = 'সেটিংস';
  static const meAbout = 'অ্যাপ সম্পর্কে';
  static const meDeveloper = 'ডেভেলপার';

  // Settings
  static const setTheme = 'থিম';
  static const setThemeSystem = 'ফোনের মতো';
  static const setThemeLight = 'হালকা';
  static const setThemeDark = 'গাঢ়';
  static const setTextSample = 'খবরের লেখা এই আকারে দেখাবে।';
  static const setTextSizes = ['ছোট', 'স্বাভাবিক', 'বড়', 'আরও বড়', 'সবচেয়ে বড়'];
  static const setDaily = 'সকাল ৮টার নোটিফিকেশন';
  static const setEvening = 'রাতের রিমাইন্ডার';
  static const setEveningSub = 'শুধু দিনের অনুশীলনী বাকি থাকলে';
  static const setEveningTime = 'রিমাইন্ডারের সময়';
  static const setEveningTimes = ['সন্ধ্যা ৭টা', 'রাত ৮টা', 'রাত ৯টা', 'রাত ১০টা', 'রাত ১১টা'];
  static const setBlocked = 'ফোনের সেটিংসে এই অ্যাপের নোটিফিকেশন বন্ধ আছে।';
  static const setBlockedOne = 'ফোনের সেটিংসে এই নোটিফিকেশনটি বন্ধ আছে।';

  /// Abroad the clock on the wall says something else.
  static String dhakaTime(String time, {required bool abroad}) => abroad ? 'বাংলাদেশ সময় $time' : time;
  static String setDailyWhen({required bool abroad}) => 'সাধারণত ${dhakaTime('সকাল ৮টা থেকে ৯টার', abroad: abroad)} মধ্যে আসে। ফোন ব্যাটারি বাঁচাতে গেলে আরও দেরি হতে পারে।';
  static const setNotifHelp = 'নোটিফিকেশন আসছে না?';
  static const setStorage = 'স্টোরেজ';
  static String setStorageMeta(int n, String mb) => 'ফোনে ${_n(n)}টি সংখ্যা · $mb এমবি';
  static const setPrivacy = 'গোপনীয়তা নীতি';
  static const setPrivacySub = 'আপনার উত্তর, ফল ও সংরক্ষিত খবর আমাদের কাছে আসে না, এই ফোনেই থাকে।';
  static const setPrivacyBackup = 'ফোনে Google ব্যাকআপ চালু থাকলে একটি কপি আপনার নিজের Google অ্যাকাউন্টেও থাকে।';
  static const setLicences = 'ওপেন সোর্স লাইসেন্স';
  static const setChannel = 'টেলিগ্রাম চ্যানেল';
  static const setBot = 'টেলিগ্রাম বট';
  static const setShareApp = 'অ্যাপটি শেয়ার করুন';
  static String setVersion(String v) => 'সংস্করণ $v';

  // When no notification comes
  static const help1 = 'এই অ্যাপের নোটিফিকেশন চালু আছে কি না দেখুন।';
  static const help2 = 'ব্যাটারি সেটিংসে অ্যাপটিকে Unrestricted বা No restrictions করে দিন। $_help2Why';

  /// Up to Android 11 that page lists all apps.
  static const help2Old = 'ব্যাটারি সেটিংসের পাতায় All apps বেছে অ্যাপটি খুঁজে নিন, তারপর Don’t optimize করে দিন। $_help2Why';
  static const _help2Why = 'ব্যাটারি বাঁচাতে গিয়ে ফোন অনেক সময় নোটিফিকেশন আটকে দেয়।';
  static const helpXiaomi = 'অ্যাপটির Autostart চালু করুন।';
  static const helpOppo = 'অ্যাপটির Allow auto-launch ও Allow background activity চালু করুন।';
  static const helpTecno = 'Phone Master-এর Auto-start management-এ অ্যাপটি চালু করুন।';
  static const helpSamsung = 'Background usage limits থেকে অ্যাপটি Never sleeping apps-এ রাখুন।';
  static String helpAlarm({required bool abroad}) => 'নোটিফিকেশন ${dhakaTime('ঠিক ৮টা ৫ মিনিটে', abroad: abroad)} পেতে ‘অ্যালার্ম ও রিমাইন্ডার’-এর অনুমতি দিন।';
  static const helpStopped = 'Force stop করলে বা সাম্প্রতিক অ্যাপের তালিকা থেকে মুছে দিলে কিছু ফোনে অ্যাপ আবার না খোলা পর্যন্ত নোটিফিকেশন আসে না।';
  static const helpBtn = 'ফোনের সেটিংস খুলুন';
  static const helpNote = 'নোটিফিকেশন না এলেও অ্যাপ খুললেই নতুন সংখ্যা পাবেন।';

  // The first start
  static const onb1 = 'প্রতিদিন সকাল ৮টায় বিসিএসের জন্য বাছাই করা খবর, প্রিলি ও লিখিত দুই পরীক্ষার জন্য গোছানো।';
  static const onb2 = 'পড়া শেষে কয়েকটি প্রশ্ন; নম্বর প্রিলির নিয়মে।';
  static const onb3 = 'ইন্টারনেট ছাড়াও পড়া যায়। বিনা মূল্যে, বিজ্ঞাপন নেই, অ্যাকাউন্ট লাগে না।';
  static const onbNotGov = 'এটি সরকারি অ্যাপ নয়। বাংলাদেশ সরকারী কর্ম কমিশন (বিপিএসসি) বা সরকারের কোনো দপ্তরের সঙ্গে এর সম্পর্ক নেই।';
  static const onbAi = 'খবরের সারাংশ ও প্রশ্ন এআই দিয়ে তৈরি, তাই ভুল থাকতে পারে। গুরুত্বপূর্ণ তথ্য মূল প্রতিবেদনে মিলিয়ে নিন।';
  static const onbNotifAsk = 'সকাল ৮টায় নতুন সংখ্যা এলে জানিয়ে দেব।';
  static const onbAllow = 'নোটিফিকেশন চালু করুন';
  static const onbSkip = 'এখন নয়';
  static const onbStart = 'পড়া শুরু করুন';

  // Notifications
  static const notifChDaily = 'দৈনিক ব্রিফিং';
  static const notifChDailyDesc = 'নতুন সংখ্যার নোটিফিকেশন';
  static const notifChEvening = 'রাতের রিমাইন্ডার';
  static const notifChEveningDesc = 'দিনের অনুশীলনী বাকি থাকলে';
  static const notifLocalTitle = 'বিসিএস দৈনিক ব্রিফিং';
  static const notifLocalBody = 'আজকের ব্রিফিং পড়ার সময় হয়েছে।';
  static String notifTitle(String dayMonth) => 'বিসিএস দৈনিক ব্রিফিং · $dayMonth';
  static String notifBody(String headline, int n, int q, {required bool weekly}) => '$headline · ${[S.counts(n, q), if (weekly) 'সঙ্গে সাপ্তাহিক রিভিশন'].join(', ')}';
  static const notifEveningTitle = 'আজকের অনুশীলনী বাকি আছে';
  static const notifEveningBody = 'দু-এক মিনিটেই শেষ করা যাবে।';

  // When something fails
  static const errNetwork = 'ইন্টারনেট সংযোগ পাওয়া যাচ্ছে না।';
  static const errServer = 'এই মুহূর্তে সংখ্যা আনা যাচ্ছে না। একটু পরে আবার চেষ্টা করুন।';
  static const errClock = 'নিরাপদ সংযোগ পাওয়া যাচ্ছে না। ফোনের তারিখ ও সময় ঠিক আছে কি না দেখুন।';
  static const errNotOnPhone = 'এই সংখ্যাটি ফোনে নেই। ইন্টারনেট চালু করে আবার খুলুন।';
  static const errLink = 'খোলার মতো অ্যাপ পাওয়া যায়নি, তাই ঠিকানাটি কপি করা হয়েছে';
  static String pdfName(String date, String channel) => '$appFull · $date · টেলিগ্রাম $channel';
  static const errPdf = 'পিডিএফ তৈরি করা যায়নি। ফোনে জায়গা আছে কি না দেখে আবার চেষ্টা করুন।';
  static const errPdfOpen = 'পিডিএফ খোলার মতো অ্যাপ এই ফোনে নেই। ফাইলটি ফোনে রাখতে বা শেয়ার করতে পারেন।';
  static const errPdfSave = 'পিডিএফ ফোনে রাখা যায়নি।';
  static const errShare = 'শেয়ার করা যায়নি।';
  static const errSpace = 'ফোনে জায়গা কম। নতুন সংখ্যা রাখা যাচ্ছে না।';
  static const errSpaceAnswers = 'ফোনে জায়গা কম। আপনার উত্তর রাখা যাচ্ছে না।';
  static const errSpaceSave = 'ফোনে জায়গা কম। সংরক্ষণ করা যায়নি।';
  static const errStart = 'অ্যাপটি খোলা যাচ্ছে না। ফোনে জায়গা আছে কি না দেখে আবার চেষ্টা করুন।';
  static const errPart = 'এই অংশটি দেখানো যাচ্ছে না।';
  static const errSettings = 'ফোনের সেটিংস খোলা যায়নি।';
  static const errSchema = 'এই সংখ্যাটি দেখতে অ্যাপ আপডেট করতে হবে।';

  // A new version of the app
  static const updTitle = 'অ্যাপের নতুন সংস্করণ এসেছে';
  static const updMust = 'এই সংস্করণে আর নতুন সংখ্যা আসবে না। নতুন সংস্করণ নামিয়ে নিন।';

  // The PDF
  static const pdfMaking = 'পিডিএফ তৈরি হচ্ছে…';
  static const pdfOpen = 'খুলুন';
  static const pdfSave = 'ফোনে রাখুন';
  static const pdfSaved = 'পিডিএফ ফোনে রাখা হয়েছে';
  static const pdfPage = 'পৃষ্ঠা';
  static String pdfPages(int n) => '${_n(n)} $pdfPage';
  static const pdfFooter = 'এআই দিয়ে তৈরি নোট · সরকারি প্রকাশনা নয় · গুরুত্বপূর্ণ তথ্য মূল সূত্রে মিলিয়ে নিন';
  static const pdfAnswers = 'উত্তর ও ব্যাখ্যা';
  static const pdfAnswersNote = 'উত্তর শেষে দেওয়া আছে। আগে নিজে চেষ্টা করুন।';
  static const pdfWeeklyAnswers = 'সাপ্তাহিক অনুশীলনীর উত্তর ও ব্যাখ্যা';
  static const pdfLegal =
      'খবরগুলো উল্লেখ করা সংবাদমাধ্যমের প্রতিবেদন থেকে সংক্ষেপে লেখা। এআই বিশ্লেষণ, সাধারণ জ্ঞান ও প্রশ্ন এআইয়ের তৈরি, তাই পরীক্ষার আগে মিলিয়ে নিন। এটি সরকারি প্রকাশনা নয়; বাংলাদেশ সরকারী কর্ম কমিশনের (বিপিএসসি) সঙ্গে এর কোনো সম্পর্ক নেই।';

  // Shared texts
  static String shareStory(String headline, String date, String url) => '$headline\n$appFull, $date\nএআই দিয়ে তৈরি সারাংশ। মূল প্রতিবেদন: $url';
  static String shareEdition(String date, int n, int q, String shareUrl) => '$appFull, $date\n${counts(n, q)}\n$shareUrl';
  static String resultOf(String quiz, int n, int r) => '$quiz: ${resScore(n, r)}';
  static const shareCardFooter = 'এআই দিয়ে তৈরি অনুশীলনী · বিপিএসসির প্রশ্ন নয়';
  static String shareApp(String shareUrl) => '$appName: বিসিএসের জন্য প্রতিদিনের বাছাই করা খবর, সঙ্গে অনুশীলনী। বিনা মূল্যে, বিজ্ঞাপন ছাড়া।\n$shareUrl';

  // About the app
  static const aboutNotGovTitle = 'সরকারি অ্যাপ নয়';
  static const aboutNotGov =
      'এটি একজন স্বাধীন ডেভেলপারের তৈরি পড়ার সহায়ক অ্যাপ। বাংলাদেশ সরকার, বাংলাদেশ সরকারী কর্ম কমিশন (বিপিএসসি) বা অন্য কোনো সরকারি দপ্তরের সঙ্গে এর সম্পর্ক নেই। তারা অ্যাপটি তৈরি, যাচাই বা অনুমোদন করেনি। পরীক্ষার বিজ্ঞপ্তি, তারিখ, সিলেবাস ও ফলের জন্য শুধু বিপিএসসির ওয়েবসাইট দেখুন।';
  static const aboutAiTitle = 'লেখাগুলো কীভাবে তৈরি হয়';
  static const aboutAi =
      'প্রতিদিন কয়েকটি সংবাদমাধ্যমের খবর থেকে এআই সারাংশ, নোট ও প্রশ্ন তৈরি করে। প্রকাশের আগে সব লেখা মানুষ যাচাই করে না, তাই তথ্য, সংখ্যা, নাম বা অনুবাদে ভুল থাকতে পারে। "প্রতিবেদন থেকে" লেখা অংশ মূল খবরের সঙ্গে মিলিয়ে রাখা হয়। বিশ্লেষণ, পটভূমি ও সাধারণ জ্ঞান প্রতিবেদনের বাইরের। গুরুত্বপূর্ণ তথ্য মূল প্রতিবেদন, বই বা দাপ্তরিক সূত্রে মিলিয়ে নিন।';
  static const aboutSourcesTitle = 'খবরের সূত্র ও স্বত্ব';
  static const aboutSources = 'প্রতিটি খবরের নিচে প্রকাশকের নাম, প্রকাশের তারিখ ও মূল প্রতিবেদনের লিংক আছে। মূল প্রতিবেদনের স্বত্ব প্রকাশকের। নিচের প্রকাশকেরা এই অ্যাপ তৈরি, যাচাই বা অনুমোদন করেনি।';
  static const aboutTakedown = 'আপনি প্রকাশক বা স্বত্বাধিকারী হলে এবং কোনো লেখা নিয়ে আপত্তি থাকলে শিরোনাম ও তারিখসহ নিচের ঠিকানায় লিখুন। লেখাটি দেখে সংশোধন করা বা সরিয়ে নেওয়া হবে।';
  static const aboutOfficialTitle = 'সরকারি তথ্যের মূল ঠিকানা';
  static const aboutOfficial = 'বাংলাদেশ সরকারী কর্ম কমিশন';
  static const aboutContact = 'যোগাযোগ ও খবরের সূত্র';

  // The privacy policy and the licences
  static const legalBengali = 'বাংলা';
  static const legalEnglish = 'English';
  static String legalVersion(String v, DateTime day) => '${setVersion(_n(v))} · ${bnDate(day)}';
  static String legalVersionEnglish(String v, String day) => 'Version $v · $day';
  static const licNote = 'অ্যাপটি এসব ওপেন সোর্স কোড ও ফন্ট দিয়ে তৈরি। যেকোনো নামে চাপলে তার লাইসেন্স দেখা যাবে।';
  static String licCount(int n) => '${_n(n)}টি লাইসেন্স';

  // Telling the developer about a mistake, by e-mail
  static String reportSubject(String key, String id) => 'ভুল জানাচ্ছি: $key · $id';
  static String reportBody(String title, String version) => '$title\n\nকোথায় ভুল আছে, লিখুন:\n\n\n(অ্যাপের সংস্করণ $version)';

  // The developer
  static const devTitle = 'ডেভেলপার';
  static const devRole = 'সহপ্রতিষ্ঠাতা ও সিওও, Unique Labs';
  static const devPlace = 'রাজশাহী, বাংলাদেশ';
  static String devPhoto(String name) => '$name-এর ছবি';
  static String devWork(String name, String bot) =>
      '$name ২০১৯ সালে সহপ্রতিষ্ঠাতা হিসেবে Unique Labs গড়ে তোলেন; তিনি প্রতিষ্ঠানটির সিওও এবং এর নয়টি ক্রোম এক্সটেনশনের সব কটির ডেভেলপার। এই অ্যাপ ও টেলিগ্রাম বট $bot তাঁর তৈরি।';
  static const devScience = 'তিনি রাজশাহী বিশ্ববিদ্যালয়ে বায়োকেমিস্ট্রি ও মলিকুলার বায়োলজির গবেষক। বিএসসি (সম্মান) করেছেন ২০২১–২০২৬ সালে; এখন ক্যানসার বায়োলজিতে মাস্টার্স করছেন।';
  static const devExtensions = 'ক্রোম এক্সটেনশন';
  static const devExtensionsOf = 'Unique Labs-এর সব কটি';
  static const devPaper = 'গবেষণাপত্র';
  static const devCoAuthor = 'সহলেখক';
  static const devLanguages = 'ভাষা: বাংলা ও ইংরেজি';
  static const devCopy = 'কপি করুন';
  static const devCopyHint = 'ঠিকানা কপি করতে চেপে ধরে রাখুন।';
  static const devContact = 'যোগাযোগ';
  static const devLinks = ['ইমেইল', 'ওয়েবসাইট', 'টেলিগ্রাম', 'হোয়াটসঅ্যাপ', 'ফেসবুক', 'ইনস্টাগ্রাম', 'এক্স', 'লিংকডইন', 'গিটহাব', 'ORCID', 'Google Scholar', 'Unique Labs'];

  // For screen readers
  static const a11yWasRead = 'পড়া হয়েছে';
  static String a11yRead(int n) => 'খবর ${_n(n)}, পড়া হয়েছে';
  static String a11yUnread(int n) => 'খবর ${_n(n)}, পড়া হয়নি';
  static String a11yTab(String name) => '$name, ট্যাব';
  static String a11yQuestion(int n, String said) => 'প্রশ্ন ${_n(n)}: $said';
  static String a11yPager(int i, int n, int read) => 'খবর ${_n(i)}, মোট ${_n(n)}টি, ${_n(read)}টি পড়া হয়েছে';
  static const a11yPagerHint = 'সব খবর দেখুন';
  static String a11yOption(String opt, String text) => 'উত্তর $opt: $text';
  static const a11yChosen = 'আপনার উত্তর';
  static String a11yMonth(String month, int days, int done) => done == 0 ? '$month, কোনো দিনের বৃত্ত ভরাট হয়নি' : '$month, ${_n(days)} দিনের মধ্যে ${_n(done)} দিনের বৃত্ত ভরাট';

  // Times
  static const timeNow = 'এইমাত্র';
  static String timeMin(int n) => '${_n(n)} মিনিট আগে';
  static String timeHour(int n) => '${_n(n)} ঘণ্টা আগে';
  static String timeToday(String clock) => 'আজ $clock';
  static String timeYesterday(String clock) => 'গতকাল $clock';

  /// How long ago [at] was, or when, on the phone's own clock.
  static String when(DateTime at, DateTime now) {
    final t = at.toLocal(), n = now.toLocal(), ago = n.difference(t);
    if (ago.inMinutes < 1) return timeNow;
    if (ago.inHours < 1) return timeMin(ago.inMinutes);
    final days = DateTime.utc(n.year, n.month, n.day).difference(DateTime.utc(t.year, t.month, t.day)).inDays;
    if (days == 0) return ago.inHours < 6 ? timeHour(ago.inHours) : timeToday(bnClock(t));
    return days == 1 ? timeYesterday(bnClock(t)) : bnDayMonth(t);
  }
}
