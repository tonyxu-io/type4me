# TypeX for iPhone Privacy Policy / 隐私政策

Last updated: December 27, 2026 · 更新日期：2026 年 12 月 27 日

[English](#english) · [中文](#中文)

## English

TypeX for iPhone is a voice keyboard. You press the mic on the keyboard, TypeX records your speech, sends it to a speech recognition service you choose, and inserts the text. The developer runs no servers for this app and receives none of your data.

### What leaves your iPhone

Apart from iCloud Sync, described below, TypeX sends data only to the third-party services you set up yourself, with your own account and API key, and only after you agree in the app:

- **Speech recognition service** (for example Volcano Engine, Soniox, Deepgram or OpenAI). It receives the audio recorded from when you press the mic until you tap Done, for dictation and for spoken commands, and your hotwords if you use them.
- **Text model service** (for example DeepSeek, OpenAI, Anthropic Claude or Google Gemini), unless Dictation Cleanup is set to As Spoken. It receives the recognized text. When you select text on the keyboard and say what it should be, it receives the selected text and what you said. With Smart Cleanup and when correcting a selection it also receives up to 300 characters before the cursor and 100 after it in the field you are typing into, so names and tone match what is already there; this is never read from password, one-time-code or card fields, is skipped when it looks like a credential, and can be turned off with Read Field Context in Settings › Privacy & Data.
  If you turn on Smart Ranking (off by default, with its own request for permission), it also receives what you type in Chinese with the TypeX keyboard, as you type and each time you pause: the pinyin, characters you have already picked for the word or sentence you are typing, up to 10 candidate words, and the text before the cursor (up to 40 characters, picked ones included). It returns a corrected sentence, offered as one more candidate, and the order of the candidates. As you type English, it receives the word you are typing and the text before the cursor (up to 40 characters), and returns a corrected spelling, offered the same way; this leaves out fields an app marks as names, addresses and the like, and fields where the app turns autocorrection off. Nothing is sent from password, one-time-code or card fields, or when the text before the cursor looks like a credential. With Read Field Context off, the text before the cursor is left out, but the pinyin, the English word, the candidates and the characters already picked are still sent.
  To fit how you write, a short extract of what the keyboard has learned (described below) goes along with these questions: up to 5 sentences you recently typed with it, in whatever app, 120 characters in all, if Use Recent Typing is on (the default once Smart Ranking is on); up to 8 phrases you often use, if Suggested Phrases is on, and up to 8 picks (the pinyin and the word you chose), if Learn My Picks is on. It is left out in the same fields, in fields an app marks as names, addresses and the like, and with Field Context off.
  If you also turn on Suggested Phrases (off by default), the text model receives up to 40 characters before the cursor when the keyboard opens and after each thing you enter in Chinese, to suggest what comes next. The same fields are left out, as are fields an app marks as names, addresses and the like. With Read Field Context or Smart Ranking off, nothing is sent for suggestions.
  If you turn on AI Assist (off by default, with its own request for permission, apart from Smart Ranking; if you had agreed to Smart Ranking before the two were separated, that agreement goes on covering what it named), you can have text corrected, rewritten or translated. Apart from the checking described next, showing the buttons sends nothing. Only when you tap Politer, Shorter or Translate does the text model receive the text you selected or, with none selected, the text before the cursor, up to 1,000 characters. When you select text, tap Correct and confirm sending, it receives only the text you selected, also up to 1,000 characters, and nothing around it. The result is shown to you first and replaces your text only when you tap Replace. The same fields are left out, as is text that looks like a credential. With Read Field Context off, only text you select is sent. Neither the text nor the result is kept.
  AI Assist includes Smart Proofreading, which looks for mistakes in what you wrote. It starts on Manual: nothing is sent automatically, and a check you start sends the last sentence or up to 1,000 characters before the cursor, with up to 100 characters before those. If you set it to Assist or Active, it sends the sentence you just finished to the text model **automatically, in the background**, after you pause, type a mark or finish dictating: usually up to 300 characters, or up to 1,000 of what you dictated, with up to 100 characters before it for context. It does so only in ordinary text fields: not in the fields left out above, nor in search, web address, email or number fields, those an app marks as names, addresses and the like, or those where the app turned correction off. Text that looks like a credential isn't sent. With Read Field Context off, or without your permission, nothing is sent for this. Misspelled English is also looked up on your iPhone without sending anything. Plain misspellings are fixed right away and can be undone; other changes are only suggested. The text, the suggestions and what you ignore are not saved; only how many fixes of each kind you kept or undid is, on this iPhone. If you agreed to AI Assist before this was added, nothing is sent for it until you agree again.
  With AI Assist on, you can also have replies drafted to a message you copied. Only when you tap Reply does the keyboard read the clipboard for this, and the text model receives the copied message (up to 2,000 characters), including what the other person wrote in it, up to 300 characters before the cursor and, if Smart Ranking is also on, the recent sentences and phrases described above. Copied text that looks like a credential or that a password manager marked as private isn't sent, and nothing is read or sent in the fields listed above or in fields an app marks as names, addresses and the like. With Read Field Context off, only the copied message is sent. A draft goes into the field only when you tap it, and TypeX never sends it for you. If you copied a screenshot of a chat instead, the keyboard first reads its text on your iPhone and sends nothing if there is none or if it looks like a credential. Otherwise the text model receives the whole screenshot in a smaller size, including the chat's title, names, profile pictures and every message in it. If the model can't view images, it is sent the text read in the screenshot as well (up to the last 2,000 characters). The message, the screenshot and the drafts are not saved.
  With AI Assist on, you can also hold the mic, or tap Speak a Command, and speak a command. The text model then receives the command as recognized, the text you selected (up to 2,000 characters) and the text before the cursor (up to 1,000 characters). Only when the command is about replying or about something you copied does the keyboard read the clipboard, and the copied text (up to 2,000 characters), including what another person wrote in it, is sent too. Text that looks like a credential isn't sent, nor is copied text that a password manager marked as private, and commands are off in the fields listed above and in fields an app marks as names, addresses and the like. With Read Field Context off, the text before the cursor is left out. You see the result first; it goes into the field only when you tap it, and TypeX never sends it for you. Commands and their results are not saved, in the dictation history either.

These services handle the data under their own privacy policies and your agreement with them. Your permission goes on when you change to another provider, model or address: from then on the new service receives the same data, and you aren't asked again. You are asked again before a new kind of data is sent. With iCloud Sync on, your permission, and withdrawing it, also counts on your other iPhones. You can withdraw your permission anytime in Settings › Privacy & Data, which stops dictation until you agree again and turns Smart Ranking and AI Assist off.

### iCloud Sync

TypeX can keep your iPhones alike through your own iCloud. It asks you once, and nothing is synced before you turn it on. It needs iCloud Drive and Passwords & Keychain turned on for iCloud. Change your mind anytime with iCloud Sync in Settings › Privacy & Data.

With it on, these are synced:

- your speech service and text model setup, **API keys included**, and the context file's address and token
- your dictation history, the typed text in the history and the recent sentences the keyboard has kept
- hotwords, snippets, quick phrases and the address for them, and your custom cleanups
- the picks, corrections and phrases the keyboard has learned, with their counts, times and places, and blocked words
- settings, including the switches that decide what is kept or sent
- what you agreed to send to third-party AI services, or withdrew. Your agreement counts on your other iPhones without asking again, so turn sync on only if all iPhones signed in to your Apple Account are yours

How it is protected and removed:

- Everything is encrypted on your iPhone before it goes to TypeX's own space in your iCloud. The key is kept in your iCloud Keychain, which Apple encrypts end to end. Neither the developer nor Apple can read the content. Apple can see that the files exist, with their sizes, dates and names, which hold a random number for each iPhone.
- Synced text can hold sensitive things you typed or said. Anyone who can unlock an iPhone signed in to your Apple Account can see it there.
- What you delete or clear is deleted on your other iPhones when they next sync. A mark that it was deleted, a fingerprint without the text, is kept in the encrypted file for 180 days so that every iPhone hears of it.
- Turning iCloud Sync off removes this iPhone's file from iCloud, right away or as soon as iCloud can be reached and TypeX is open. What your other iPhones already have stays on them and in their files. Delete Synced Data in iCloud removes the files of all your iPhones and the key, and turns sync off on each of them when it next syncs. Neither deletes anything on the iPhones.
- If you sign in to a different iCloud account, sync pauses until you say it may use that account.
- Typing reports, the diagnostics log and the typing totals of each iPhone are not synced.

### What TypeX keeps on your iPhone

What follows is kept on this iPhone. With iCloud Sync on, what is listed above is also kept, encrypted, in your iCloud and on your other iPhones; where it says below that something stays on this iPhone or is never sent, iCloud Sync is the exception.

- Your dictation history, hotwords, snippets and custom cleanups are stored on this iPhone.
- API keys are stored in the iOS Keychain. If you turn on Record in Keyboard, the keyboard gets its own copy there, deleted when you turn it off or withdraw your permission. Smart Ranking does the same with the text model's key.
- If you turn on Suggested Phrases, the keyboard remembers the Chinese words and short sentences (up to 20 characters) you type with it: how often, when last, whether it was all you said and in what kind of place (start or middle of a sentence, whether the text looks technical, the type of return key and, mid-sentence, the one or two characters before). This record is kept on this iPhone and left out of backups. With Smart Ranking on, your most used phrases go to your text model as described above; the counts, times and places are never sent to it. Nothing is recorded in password, one-time-code, card or digit-only fields, in fields an app marks as names, addresses and the like, or when the text before the cursor looks like a credential.
- With On-Device Ranking on (the default), a small language model inside the keyboard compares the candidates for what you type with up to 32 characters before the cursor, to put the one that fits first. If the model can't be used, it goes by your picks and phrases described below. This happens entirely on this iPhone; nothing about it is stored or sent. With Read Field Context off, and in password, one-time-code and card fields, it leaves out the text before the cursor. With Smart Ranking also on, short words it can decide are no longer sent to your text model.
- With Learn My Picks on (the default), the keyboard remembers which candidate you picked for which pinyin, including any English in it, how often and when last, so that it comes first the next time. This record is kept on this iPhone and left out of backups. With Smart Ranking on, up to 8 picks at a time go to your text model as described above, which may then put another candidate first. Nothing is recorded in the fields listed above.
- The keyboard keeps one average of how far from the middle of the keys your fingers land, to tell which key you meant. It holds no letters and no single touches, stays on this iPhone and in its backups, is never sent, and goes when you delete the app.
- With Learn My Corrections on (the default), the keyboard remembers which word you put in place of one you had just typed: the letters typed, the right word, how often and when last, so that it is offered the next time. When you change a few words of a suggested sentence, it also remembers the suggestion and your version (up to 20 characters each). It holds up to 500 and is kept on this iPhone and left out of backups. The record itself is never sent to the services you set up. With Smart Ranking on, a word offered because of it goes to your text model like any other candidate, and the word you picked instead may also be recorded as a pick. Nothing is recorded in the fields listed above, with Field Context off, or for words that look like a credential. You can see and delete each one in Settings › Typing › Advanced › Learn My Corrections.
- With Keep in History on (off by default), what you type with this keyboard is kept with the pinyin or letters you typed and the time, and shows in the history on Home. Up to 300 entries; those older than 30 days are no longer shown and are deleted the next time something is saved. For the totals on Home, the keyboard also keeps how many characters and how many times you typed on each day, without the text; these counts stay when the entries expire. All of it is kept on this iPhone, isn't backed up and is never sent to the services you set up; turning the switch off deletes both. With iCloud Sync on, the entries sync, but the totals don't. Deleting one entry takes it out of the counts. Nothing is kept or counted from the fields listed above, when the text before the cursor or the text you typed looks like a secret, or when you type in TypeX itself. When you fix typed text in the history, words typed much the same way are added to Learn My Corrections. When you fix a dictation, only words you select become hotwords, which go to the speech service as described above.
- Quick phrases, and the address you enter for them, are kept on this iPhone and in its backups until you delete them. The date and time are filled in on this iPhone, and the address is the one you typed; your location is never used. Inserting a phrase sends nothing. Once in a text field, it is treated like any other text there.
- With Smart Ranking on, the keyboard also keeps the sentences you type with it, in any app, so that the text model can take what you are busy with into account as described above. With Suggested Phrases on, the keyboard also offers them to you again, which sends nothing. It keeps up to 200, drops those older than 30 days when it next adds one, and never uses them after that. Sentences with long numbers, email addresses or links, or that look like credentials, are not kept, and nothing is recorded in the fields listed above or with Field Context off. Text typed with other keyboards, received messages and dictation are not part of it. The record is kept on this iPhone and left out of backups. Turning off Use Recent Typing deletes it.
- Touching and holding a word above the keys lets you undo what was just learned, delete every record of that word, or block it. Blocked words, and when you blocked them, are kept on this iPhone, up to 500, left out of backups and never sent to the services you set up. You can see and remove them in Settings › Typing › Advanced › Blocked Words.
- Settings › Privacy & Data › Export & Import can save your hotwords, quick phrases, fuzzy pinyin pairs, picks, corrections, phrases, recent sentences and blocked words, with their counts, times and places, as one file. Apart from iCloud Sync, this is the only way the counts, times and places leave this iPhone, and it happens only when you export and choose where the file goes. You pick which kinds to include. API keys, dictation history and the address for your quick phrases are never in it, and anything that looks like a credential, long number, email address or link is left out, though a check like this can miss things. The file isn't encrypted, so whoever has it can read it. Importing a file adds to the records described above, which follow the same rules; the file is read on this iPhone and sent nowhere.
- A diagnostics log of session events, such as when the keyboard came up and was first touched (not the text you dictate or type), is kept on this iPhone. It is shared only if you copy it yourself. Settings also shows how Smart Ranking and Suggested Phrases last went: the time and the kind of result, never what you typed.
- With Keep Recent Inputs on (off by default) in Settings › General & About › Diagnostics, and only while Keep in History is on too, the keyboard keeps a typing report on each of your last 20 inputs, to find out why typing went wrong. A report has text you typed: the letters and the keys near your touches, the candidates, what went in, the text model's raw reply, the time, the app and iOS versions, the related settings and the name of the text model. It leaves out the text before the cursor, your phrases, picks and recent sentences (only how many there were), API keys, service addresses and error messages from services. A reply found to repeat the text before the cursor or those habits is hidden, though a check like this can miss things, above all short ones such as a name, so look a report over before you share it. Nothing is recorded in the fields listed above, when the text before the cursor, what you typed, or the two together look like a secret, or when you type in TypeX itself. Reports stay on this iPhone, aren't backed up, and leave it only if you copy or share one yourself. If you fill in what you meant to type, that goes into the report you copy or share and isn't saved; it is left out if it looks like a secret. Those older than 30 days are no longer shown, and are deleted when you next open TypeX or a new report is saved. Turning off either switch deletes them all, as do Clear Typing Reports, Clear History and Clear Typing History. Deleting a single entry from the history doesn't delete a report on it.

### What TypeX does not do

- It does not log what you type with other keyboards, or record sound unless you started a recording with the mic.
- It does not use analytics, advertising or tracking, and it does not sell or share data with data brokers.
- It has no accounts.

### Update check

TypeX does not check for updates itself. New versions come through TestFlight or the App Store.

### Permissions

- **Microphone**: to record your speech from when you press the mic until you tap Done or cancel. While a voice session is on, TypeX stays active in the background between dictations by playing silent audio and holding an invisible Picture in Picture session, so that the keyboard can start the next recording. The microphone is off during that time. You can end the session at any time; it also ends after the idle time you choose in Settings, unless you set it never to.
- **Camera**: only to scan the QR code shown by Type4Me on your Mac to import your setup.
- **Keyboard Full Access**: lets the keyboard talk to the TypeX app, which does the recording. With Record in Keyboard on, the keyboard itself records and sends to the same services. With Smart Ranking on, the keyboard sends what you type to your text model and keeps your recent sentences. With AI Assist on, it sends the sentences Smart Proofreading checks, text you ask it to correct or rewrite, messages you ask it to answer and commands you speak. With Suggested Phrases on, it stores the phrases you use, and with Learn My Picks on, the candidates you pick, and with Learn My Corrections on, the words you correct. With Keep in History on, it stores what you type for the history on Home and, with Keep Recent Inputs on, for typing reports. iOS requires it for all of these.

### Deleting your data

Settings › Privacy & Data › Clear History deletes your history, dictated and typed, and the typing reports, and resets the totals on Home. Settings › Privacy & Data › Clear Typing History deletes the phrases, picks, corrections and recent sentences the keyboard has kept, the typed text in the history with its totals, and the typing reports. Blocked words stay until you remove them in Settings › Typing › Advanced › Blocked Words. Settings › Privacy & Data › Delete Speech, Text Setup & Modes removes your keys and modes. Quick phrases and your address are deleted in Settings › Quick Phrases. With iCloud Sync on, all of these deletions also reach your other iPhones that have it on. Deleting the app removes everything it stored on the iPhone except what iOS may keep in the Keychain, which can include API keys: delete those in the app first. It doesn't remove what is in iCloud: before deleting the app, use Delete Synced Data in iCloud in Settings › Privacy & Data. Preference files you exported are not affected; delete them where you saved them.

### Children

TypeX is not directed at children under 13.

### Changes and contact

We will post changes on this page. Questions: open an issue at <https://github.com/tonyxu-io/type4me/issues>.

## 中文

TypeX iPhone 版是一个语音键盘：你按下键盘上的麦克风，TypeX 录下你的话，发给你选择的语音识别服务，再把文字输入到光标处。开发者没有为这个 App 运营任何服务器，也不会收到你的任何数据。

### 哪些数据会离开你的 iPhone

除了下文的 iCloud 同步，TypeX 只把数据发给你自己配置的第三方服务（使用你自己的账号和 API Key），并且要先在 App 里征得你的同意：

- **语音识别服务**（例如火山引擎、Soniox、Deepgram、OpenAI）：接收从你按下麦克风到点完成期间录下的声音（听写和说命令都是），以及你设置的热词。
- **文本模型服务**（例如 DeepSeek、OpenAI、Anthropic Claude、Google Gemini）：接收识别出的文字；「听写整理」选「原样输出」时不发送。你在键盘上选中文字、说出它应该是什么时，它会接收选中的文字和你说的话。智能整理和选中纠正还会附上当前输入框里光标前最多 300 字、光标后最多 100 字，让专有词和语气与已有内容一致；密码、验证码和银行卡输入框一律不读，看起来像密钥的内容也会跳过，可以在「设置 › 隐私与数据」里关掉「读取输入框上下文」。
  如果打开「智能排序」（默认关闭，打开时单独征得同意），你用 TypeX 键盘打中文时，它会在你打字和停顿时接收正在输入的拼音、这次输入中已经选好的字、最多 10 个候选词和光标前的文字（连同选好的字最多 40 个），返回改正后的整句（只作为一个候选）和候选的顺序。打英文时，它会接收正在打的词和光标前最多 40 个字，返回改正后的拼写，同样只作为候选；App 标明用途的姓名、地址等输入框和关掉自动更正的输入框除外。密码、验证码和银行卡输入框，以及光标前的文字看起来像密钥时，都不发送；关掉「读取输入框上下文」后不附带光标前的文字，但仍会发送拼音、英文词、候选词和已经选好的字。
  为了贴合你的习惯，这些请求还会附上键盘记住的一小部分内容（见下文）：打开「参考打过的内容」时（打开智能排序后默认打开），最近用这个键盘打过的最多 5 句话，不分在哪个 App 里打的，合计最多 120 个字；打开「推荐词」时最多 8 个常用词，打开「记住选词」时最多 8 条选词记录（拼音和选中的词）。上面这些输入框、App 标明用途的姓名、地址等输入框，以及关掉「读取输入框上下文」时，都不附上。
  如果同时打开「推荐词」（默认关闭），键盘弹出时和每次输入中文后，文本模型还会接收光标前最多 40 个字，用来推荐接下来的内容。上面这些输入框同样不发送，App 标明用途的姓名、地址等输入框也不发送；关掉「读取输入框上下文」或「智能排序」后，不会为推荐词发送任何内容。
  打开「AI 辅助」（默认关闭，和「智能排序」分开征得同意；两者分开之前同意过智能排序的，当时列明的内容继续有效）后，可以纠错、改写和翻译文字。除了下面说的「智能纠错」，显示按钮不会发送任何内容。只有点了更礼貌、更简短或翻译，文本模型才会接收你选中的文字；没有选中时，接收光标前的文字，最多 1000 个字。选中文字后点「纠错」并确认发送，文本模型只接收你选中的文字，同样最多 1000 个字，不带前后文。结果先给你预览，点「替换」才会换掉原文。上面这些输入框和看起来像密钥的内容同样不发送；关掉「读取输入框上下文」后只发送你选中的文字。原文和结果都不保存。
  「AI 辅助」包括「智能纠错」，用来找你写的内容里的错字。默认是「仅手动」：不会自动发送，你自己点检查时，发送最后一句或光标前最多 1000 个字，另带前面最多 100 个字。你把它设为「智能辅助」或「积极」后，在你停顿、打完标点或说完一段话后，会在**后台自动**把刚写完的句子发给文本模型：通常不超过 300 个字，刚说完的话最多 1000 个字，另带它前面最多 100 个字作参考。只在普通文字输入框里这样做：上面这些输入框，搜索、网址、邮箱、数字输入框，App 标明用途的姓名、地址等输入框，以及 App 关掉了自动改正的输入框都不发送；看起来像密钥的内容也不发送。关掉「读取输入框上下文」或没有同意时，不会为此发送任何内容。英文拼写另外在本机检查，不发送。明显的拼写错误会直接改正，可以撤销；其他改动只给建议。原文、建议和你忽略的内容都不保存，只在这台 iPhone 上记下每类改动你采纳和撤销了多少次。在加入这项功能之前同意过「AI 辅助」的，重新同意之前不会为此发送任何内容。
  打开「AI 辅助」后还可以给复制的消息拟回复。只有点了「回复」，键盘才会为此读取剪贴板，文本模型会接收你复制的消息（最多 2000 个字，包括其中对方写的内容）、光标前最多 300 个字；同时打开「智能排序」时，还有上面说的最近几句话和常用词。看起来像密钥的内容和密码管理器标为私密的内容不发送；在上面这些输入框和 App 标明用途的姓名、地址等输入框里，不读取也不发送。关掉「读取输入框上下文」后只发送复制的消息。点了草稿才会插入输入框，TypeX 不会替你发送。如果复制的是聊天截图，键盘先在本机识别里面的文字，没有文字或看起来像密钥时不发送；否则文本模型会接收缩小后的整张截图，包括里面的群名、名字、头像和所有消息。模型看不了图片时，还会再发送识别出的文字（最多最后 2000 个字）。消息、截图和草稿都不保存。
  打开「AI 辅助」后还可以按住麦克风，或点「说出命令」来说命令。文本模型会接收识别出的命令、你选中的文字（最多 2000 个字）和光标前的文字（最多 1000 个字）。只有命令说到回复或复制的内容时，键盘才会读取剪贴板，并发送复制的文字（最多 2000 个字，包括其中别人写的内容）。看起来像密钥的内容和密码管理器标为私密的内容不发送；在上面这些输入框和 App 标明用途的姓名、地址等输入框里不能用命令。关掉「读取输入框上下文」后不发送光标前的文字。结果先给你预览，点一下才会插入输入框，TypeX 不会替你发送。命令和结果都不保存，也不进听写历史。

这些服务按各自的隐私政策和你与它们之间的协议处理数据。换服务商、模型或地址后，你的同意继续有效：之后同样的数据发给新的服务，不再重新询问。要发送新的种类的数据时，会再征得你的同意。打开「iCloud 同步」时，你的同意和撤回在其他 iPhone 上同样有效。你可以随时在「设置 › 隐私与数据」里撤回授权，撤回后重新同意之前不能听写，「智能排序」和「AI 辅助」也会关闭。

### iCloud 同步

TypeX 可以通过你自己的 iCloud，让你的几台 iPhone 保持一致。它会问你一次，在你打开之前不同步任何内容。需要打开 iCloud 云盘和 iCloud 的「密码与钥匙串」。可以随时在「设置 › 隐私与数据」里用「iCloud 同步」更改。

打开后，会同步这些内容：

- 识别服务和处理模型的配置，**包括 API Key**，以及背景文件的地址和令牌
- 听写历史、历史里的打字记录，以及键盘记住的最近打过的句子
- 热词、片段替换、快捷短语和它用的地址、自定义整理
- 键盘记住的选词、改正和常用词，连同次数、时间和使用场景，以及屏蔽的词
- 各项设置，包括决定保存什么、发送什么的开关
- 你对第三方 AI 服务的授权和撤回。你的同意在其他 iPhone 上同样有效，不会再问，所以请确认登录你的 Apple 账号的 iPhone 都是你自己的，再打开同步

怎样保护和删除：

- 所有内容都先在你的 iPhone 上加密，再存进你的 iCloud 里 TypeX 自己的空间。密钥保存在你的 iCloud 钥匙串里，由 Apple 端到端加密。开发者和 Apple 都看不到内容。Apple 能看到有哪些文件，以及它们的大小、日期和名字，名字里有每台 iPhone 的一个随机编号。
- 同步的文字里可能有你打过或说过的敏感内容。能解锁登录了你的 Apple 账号的 iPhone 的人，都能在那台上看到。
- 你删除或清空的内容，其他 iPhone 下次同步时也会删除。为了让每台 iPhone 都知道，删除标记会在加密的文件里保留 180 天；标记只有指纹，没有原文。
- 关掉「iCloud 同步」会从 iCloud 删除这台 iPhone 的文件，连不上 iCloud 时，等能连上并且 TypeX 打开时再删；其他 iPhone 已经有的内容留在那边和它们的文件里。「删除 iCloud 里的同步数据」会删除你所有 iPhone 的文件和密钥，其他 iPhone 下次同步时也会关掉同步。两种做法都不删除 iPhone 上的内容。
- 换成另一个 iCloud 账号后，同步会暂停，直到你同意使用那个账号。
- 输入诊断报告、诊断记录和每台 iPhone 自己的打字统计不同步。

### TypeX 在你的 iPhone 上保存什么

以下内容保存在这台 iPhone 上。打开「iCloud 同步」时，上面列出的内容还会加密保存在你的 iCloud，并保存在你的其他 iPhone 上；下文说只留在这台 iPhone 上或从不发送的，iCloud 同步除外。

- 听写历史、热词、片段替换和自定义整理保存在这台 iPhone 上。
- API Key 保存在 iOS 钥匙串里。打开「键盘内录音」后，钥匙串里会另存一份给键盘用，关闭开关或撤回授权时删除。「智能排序」对处理模型的密钥也是这样。
- 打开「推荐词」后，键盘会记住你用它打过的中文词和短句（最多 20 个字）：次数、最近一次的时间、是不是一整句，以及使用场景（在句首还是句中、内容像不像在聊技术、回车键的类型，以及在句中时前面的一两个字）。这份记录保存在这台 iPhone 上，不进备份。打开「智能排序」后，最常用的词会像上面说的那样发给文本模型；次数、时间和使用场景不会发出去。密码、验证码、银行卡和纯数字输入框，App 标明用途的姓名、地址等输入框，以及光标前的文字看起来像密钥时，都不记录。
- 打开「本机排序」时（默认打开），键盘自带的小语言模型会把候选词和光标前最多 32 个字放在一起比较，把更合适的排到最前；模型用不了时，改按下面说的选词和常用词比较。全部在这台 iPhone 上完成，不保存也不发送。关掉「读取输入框上下文」时，以及在密码、验证码和银行卡输入框里，不看光标前的文字。同时打开「智能排序」时，它能决定的短词不再发给文本模型。
- 打开「记住选词」时（默认打开），键盘会记住你打什么拼音选了哪个词（包括里面的英文）、次数和最近一次的时间，下次排在最前。这份记录保存在这台 iPhone 上，不进备份。打开「智能排序」后，每次最多有 8 条会像上面说的那样发给文本模型，它可能会把别的候选排到前面。上面列出的输入框里都不记录。
- 打开「智能排序」后，键盘还会记住你用它打过的句子，不分 App，像上面说的那样让文本模型知道你最近在忙什么。打开「推荐词」时，键盘也会把这些句子再推荐给你，这一步不发送任何内容。最多保存 200 句；超过 30 天的不再使用，并在下次保存时删除。含有长数字、邮箱、链接或看起来像密钥的句子不保存；上面列出的输入框里，以及关掉「读取输入框上下文」时，都不记录。用其他键盘打的字、收到的消息和听写的内容不在其中。这份记录保存在这台 iPhone 上，不进备份；关掉「参考打过的内容」就会删除。
- 键盘会记住你的手指平均偏离键中心多少，用来判断你想按的是哪个键。只有一个平均值，不含字母和单次落点，保存在这台 iPhone 和它的备份里，从不发送，删除 App 时一并删除。
- 打开「记住改正」时（默认打开），键盘会记住你把刚打的词换成了哪个词：打的字母、改成的词、次数和最近一次的时间，下次给出改过的词。点了推荐的整句又改掉几个字时，也会记住原来的句子和改成的句子（各最多 20 个字）。最多 500 条，保存在这台 iPhone 上，不进备份。这份记录本身不会发给你配置的服务；打开「智能排序」后，因此排进候选的词会和其他候选一样发给文本模型，你重新选的那个词也可能记为一条选词记录。上面列出的输入框里、关掉「读取输入框上下文」时，以及看起来像密钥的词，都不记录。每一条都可以在「设置 › 打字 › 高级 › 记住改正」里查看和删除。
- 打开「记入历史」时（默认关闭），用这个键盘打的字会连同打的拼音或字母和时间保存下来，显示在首页的历史里。最多 300 条；超过 30 天的不再显示，并在下次保存时删除。为了首页的统计，键盘还会记下每天打了多少字、多少次，不含内容；记录过期后这些数字仍会保留。记录和数字都保存在这台 iPhone 上，不进备份，从不发给你配置的服务；关掉开关就会一起删除，删除一条记录也会减去它的数字。打开「iCloud 同步」时，记录会同步，统计不同步。上面列出的输入框里、光标前的文字或打的内容看起来像密钥时，以及在 TypeX 自己里打字时，都不记录，也不计数。你在历史里改正一条打字记录时，打法相近的词会加进「记住改正」的记录；改正听写记录时，只有你选上的词才会加为热词，热词会像上面说的那样发给语音识别服务。
- 快捷短语和你为它填写的地址存在这台 iPhone 和它的备份里，直到你删除。日期和时间在这台 iPhone 上填入，地址就是你填的那一个，不会读取定位。插入短语不发送任何内容；进了输入框之后，和其他文字一样对待。
- 长按键盘上方的词，可以撤销刚学到的、删除这个词的全部记录，或者屏蔽它。屏蔽的词和屏蔽的时间保存在这台 iPhone 上，最多 500 个，不进备份，也不会发给你配置的服务。可以在「设置 › 打字 › 高级 › 屏蔽的词」里查看和删除。
- 「设置 › 隐私与数据 › 导出与导入」可以把热词、快捷短语、模糊音、选词记录、改正记录、常用词句、最近打过的句子和屏蔽的词，连同次数、时间和使用场景，存成一个文件。除了 iCloud 同步，次数、时间和使用场景只会这样离开这台 iPhone，而且只在你导出并选好去处时发生。包含哪几类由你选；API Key、听写历史、历史里的打字记录和快捷短语用的地址不在其中，看起来像密钥、长数字、邮箱或链接的内容会排除，但这类检查可能有遗漏。文件没有加密，拿到它的人都能看到内容。导入文件会加到上面说的这些记录里，遵守同样的规则；文件只在这台 iPhone 上读取，不发送给任何人。
- 诊断记录只记录会话事件，比如键盘什么时候出现、什么时候第一次被触摸（不含你说的和打的内容），保存在本机，只有你自己复制时才会分享出去。设置里还会显示智能排序和推荐词最近一次的结果，只有时间和结果类型，不含你打的内容。
- 打开「设置 › 通用与关于 › 诊断记录」里的「记录最近的输入」时（默认关闭），并且「记入历史」也打开时，键盘会为最近 20 次输入各保存一份输入诊断报告，用来查明打字为什么出错。报告里有你打的内容：打的字母和触点旁边的键、候选、上屏的字、文本模型的原始回复、时间、App 和 iOS 版本、相关设置和文本模型的名称。不含光标前的文字，不含常用词、选词和近期句子的内容（只有数量），也不含 API Key、服务地址和服务返回的错误文字。发现回复重复了光标前的文字或这些习惯时，会隐藏整条回复，但这类检查可能有遗漏，尤其是人名这样很短的内容，分享前请看一眼。上面列出的输入框里，光标前的文字、打的内容或两者连起来看起来像密钥时，以及在 TypeX 自己里打字时，都不记录。报告只保存在这台 iPhone 上，不进备份，只有你自己复制或分享时才会离开。你填的“本来想打的字”会写进复制或分享的报告，不会保存；看起来像密钥时不写进去。超过 30 天的不再显示，并在下次打开 TypeX 或保存新报告时删除。关掉这两个开关中的任何一个，或者「清空输入诊断」「清空历史」「清空打字记录」，都会全部删除。在历史里删除单条记录不会删除它的报告。

### TypeX 不做的事

- 不记录你用其他键盘输入的内容，不用麦克风开始录音时不录音。
- 不使用任何统计、广告或追踪，不出售数据，也不与数据经纪商共享。
- 没有账号体系。

### 检查更新

TypeX 自己不检查更新，新版本由 TestFlight 或 App Store 提供。

### 权限

- **麦克风**：从你按下麦克风到点完成或取消期间录音。语音会话打开时，TypeX 会在两次听写之间播放无声音频，并保持一个看不见的画中画，留在后台，好让键盘能开始下一次录音，这期间麦克风是关着的。你可以随时结束会话；闲置到你在设置里选的时间也会自动结束，除非选了从不。
- **相机**：只用于扫描 Mac 版 Type4Me 显示的二维码，导入配置。
- **键盘完全访问**：让键盘和负责录音的 TypeX App 通信；打开「键盘内录音」后，由键盘自己录音并发给同样的服务；打开「智能排序」后，键盘会把你打的内容发给处理模型，并保存你最近打过的句子；打开「AI 辅助」后，会发送「智能纠错」检查的句子、你要纠错或改写的文字、要回复的消息和说的命令；打开「推荐词」后，键盘会保存你常用的词；打开「记住选词」后，会保存你选过的词；打开「记住改正」后，会保存你改正过的词；打开「记入历史」后，会保存你打的字，显示在首页的历史里，同时打开「记录最近的输入」时也用于输入诊断。iOS 要求打开这一项才能做到。

### 删除数据

「设置 › 隐私与数据 › 清空历史」删除历史记录（包括听写的和打的）和输入诊断报告，首页的统计归零；「设置 › 隐私与数据 › 清空打字记录」删除键盘记住的词、选词、改正和最近打过的句子，以及历史里的打字记录和它的统计、输入诊断报告，屏蔽的词会保留，在「设置 › 打字 › 高级 › 屏蔽的词」里删除；「设置 › 隐私与数据 › 删除识别、处理配置和模式」删除密钥和模式；快捷短语和地址在「设置 › 快捷短语」里删除；打开「iCloud 同步」时，以上删除也会传到其他开着同步的 iPhone。删除 App 会清除它在这台 iPhone 上保存的内容，但 iOS 可能保留钥匙串里的内容，包括 API Key，请先在 App 里删除；它也不会删除 iCloud 里的数据：删除 App 之前，请先在「设置 › 隐私与数据」里点「删除 iCloud 里的同步数据」。已经导出的偏好文件不受影响，请在保存的地方删除。

### 儿童

TypeX 不面向 13 岁以下儿童。

### 变更与联系

政策变更会在本页公布。有问题请在 <https://github.com/tonyxu-io/type4me/issues> 提 issue。
