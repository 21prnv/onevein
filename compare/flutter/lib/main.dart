// The OneVein example app Tasks (examples/tasks), written in Flutter to compare the two. Same screens, colours,
// sizes and rows. Only the reminder is missing here, because it needs a plugin for each platform.
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How many made-up tasks the list starts with. Only the rows on screen are ever built.
const count = 10000;

/// Height of one row, in points.
const rowHeight = 56.0;

const verbs = ['Call', 'Email', 'Review', 'Fix', 'Plan', 'Book', 'Test', 'Write'];
const things = [
  'the design', 'the invoice', 'the release', 'the budget', 'the trip', 'the login page', 'the backup', 'the report',
  'the contract', //
];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final saved = await SharedPreferencesWithCache.create(cacheOptions: const SharedPreferencesWithCacheOptions());
  runApp(TasksApp(tasks: Tasks(saved)));
}

/// Every task, and what is saved between runs.
class Tasks extends ChangeNotifier {
  Tasks(this.saved) {
    own = saved.getStringList('own') ?? [];
    done = List.generate(count + own.length, starts, growable: true);
    for (final n in saved.getStringList('changed') ?? const <String>[]) {
      final i = int.parse(n);
      if (i < done.length) done[i] = !done[i];
    }
    finished = done.where((d) => d).length;
    look = ThemeMode.values[saved.getInt('look') ?? 0];
    refilter();
  }

  final SharedPreferencesWithCache saved;
  late final List<String> own;
  late final List<bool> done;

  /// The tasks the filter and the search let through, in order.
  List<int> rows = const [];
  int finished = 0;

  /// 0 shows all, 1 shows open tasks, 2 shows finished ones.
  int filter = 0;
  String find = '';
  ThemeMode look = ThemeMode.system;

  static bool starts(int i) => i < count && i % 3 == 0;

  String title(int i) => i < count ? '${verbs[i % 8]} ${things[i % 9]}' : own[i - count];

  void refilter() {
    final word = find.toLowerCase();
    bool keep(int i) =>
        (filter == 0 || done[i] == (filter == 2)) && (word.isEmpty || title(i).toLowerCase().contains(word));
    rows = [
      for (var i = done.length - 1; i >= count; i--)
        if (keep(i)) i,
      for (var i = 0; i < count; i++)
        if (keep(i)) i,
    ];
  }

  void toggle(int i) {
    done[i] = !done[i];
    finished += done[i] ? 1 : -1;
    HapticFeedback.selectionClick();
    if (filter != 0) refilter();
    saved.setStringList('changed', [
      for (var i = 0; i < done.length; i++)
        if (done[i] != starts(i)) '$i',
    ]);
    notifyListeners();
  }

  void show(int choice) {
    filter = choice;
    refilter();
    notifyListeners();
  }

  void search(String text) {
    find = text;
    refilter();
    notifyListeners();
  }

  void add(String name) {
    own.add(name);
    done.add(false);
    saved.setStringList('own', own);
    refilter();
    notifyListeners();
  }

  String note(int i) => saved.getString('note/$i') ?? '';

  void write(int i, String text) => text.isEmpty ? saved.remove('note/$i') : saved.setString('note/$i', text);

  void colours(ThemeMode mode) {
    look = mode;
    saved.setInt('look', mode.index);
    notifyListeners();
  }
}

/// The colours of OneVein.
class Ink extends ThemeExtension<Ink> {
  const Ink(this.bg, this.surface, this.border, this.text, this.muted, this.subtle);

  static const light = Ink(
    Color(0xffffffff), Color(0xfff4f4f5), Color(0xffe4e4e7), Color(0xff18181b), Color(0xff52525b), Color(0xff71717a), //
  );
  static const dark = Ink(
    Color(0xff111113), Color(0xff18181b), Color(0xff27272a), Color(0xfff4f4f5), Color(0xffa1a1aa), Color(0xff71717a), //
  );
  static const accent = Color(0xffdc2626);

  final Color bg, surface, border, text, muted, subtle;

  static Ink of(BuildContext context) => Theme.of(context).extension<Ink>()!;

  @override
  Ink copyWith() => this;

  @override
  Ink lerp(Ink? other, double t) => t < 0.5 ? this : other ?? this;
}

/// As in OneVein, a page in a browser gets the bigger controls.
bool get computer => switch (defaultTargetPlatform) {
  _ when kIsWeb => false,
  TargetPlatform.macOS || TargetPlatform.windows || TargetPlatform.linux => true,
  _ => false,
};

bool get apple =>
    !kIsWeb && (defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.iOS);

/// How tall fields and buttons are.
double get tall => computer ? 36 : 48;
double get size => computer ? 14 : 16;
double get corner => computer ? 8 : 12;

ThemeData theme(Ink ink, Brightness brightness) => ThemeData(
  brightness: brightness,
  scaffoldBackgroundColor: ink.bg,
  colorScheme: ColorScheme.fromSeed(seedColor: Ink.accent, brightness: brightness, primary: Ink.accent),
  splashFactory: NoSplash.splashFactory,
  highlightColor: ink.surface,
  textTheme: Typography.material2021(platform: defaultTargetPlatform).englishLike.apply(
    bodyColor: ink.text,
    displayColor: ink.text,
    letterSpacingFactor: 0,
  ),
  textSelectionTheme: const TextSelectionThemeData(cursorColor: Ink.accent),
  extensions: [ink],
);

class TasksApp extends StatelessWidget {
  const TasksApp({super.key, required this.tasks});

  final Tasks tasks;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: tasks,
    builder: (context, _) => MaterialApp(
      title: 'Tasks',
      debugShowCheckedModeBanner: false,
      theme: theme(Ink.light, Brightness.light),
      darkTheme: theme(Ink.dark, Brightness.dark),
      themeMode: tasks.look,
      home: Home(tasks: tasks),
    ),
  );
}

/// The two tabs, each with its own pages.
class Home extends StatefulWidget {
  const Home({super.key, required this.tasks});

  final Tasks tasks;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int tab = 0;
  final pages = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    final ink = Ink.of(context);
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: IndexedStack(
              index: tab,
              children: [
                NavigatorPopHandler(
                  onPopWithResult: (_) => pages.currentState!.maybePop(),
                  child: Navigator(
                    key: pages,
                    onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => TaskList(tasks: widget.tasks)),
                  ),
                ),
                Settings(tasks: widget.tasks),
              ],
            ),
          ),
          if (MediaQuery.viewInsetsOf(context).bottom == 0)
            DecoratedBox(
              decoration: BoxDecoration(
                color: ink.surface,
                border: Border(top: BorderSide(color: ink.border)),
              ),
              child: SafeArea(
                top: false,
                child: SizedBox(
                  height: defaultTargetPlatform == TargetPlatform.android ? 64 : 52,
                  child: Row(children: [item(0, 'Tasks', Drawing.list, ink), item(1, 'Settings', Drawing.gear, ink)]),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget item(int i, String name, Drawing icon, Ink ink) {
    final colour = i == tab ? Ink.accent : ink.muted;
    return Expanded(
      child: Semantics(
        button: true,
        selected: i == tab,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => i == tab && i == 0
              ? pages.currentState!.popUntil((route) => route.isFirst)
              : setState(() => tab = i),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Line(icon, colour),
              const SizedBox(height: 3),
              Text(name, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: colour)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The first page: every task, and a filter.
class TaskList extends StatefulWidget {
  const TaskList({super.key, required this.tasks});

  final Tasks tasks;

  @override
  State<TaskList> createState() => _TaskListState();
}

class _TaskListState extends State<TaskList> {
  final scroll = ScrollController();
  final find = TextEditingController();

  @override
  void dispose() {
    scroll.dispose();
    find.dispose();
    super.dispose();
  }

  void top() {
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final ink = Ink.of(context);
    final tasks = widget.tasks;
    return Material(
      color: ink.bg,
      child: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: tasks,
          builder: (context, _) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text('Tasks', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600)),
                        const Spacer(),
                        Text(
                          '${tasks.finished} of ${tasks.done.length} done',
                          style: TextStyle(fontSize: 14, color: ink.muted),
                        ),
                        const SizedBox(width: 12),
                        Semantics(
                          button: true,
                          label: 'New task',
                          child: GestureDetector(
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => NewTask(
                                  add: (name) {
                                    tasks.add(name);
                                    top();
                                  },
                                ),
                              ),
                            ),
                            child: Container(
                              width: 36,
                              height: 36,
                              alignment: Alignment.center,
                              decoration: const BoxDecoration(color: Ink.accent, shape: BoxShape.circle),
                              child: const Line(Drawing.plus, Colors.white, size: 22),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Field(
                      controller: find,
                      hint: 'Search tasks',
                      enter: TextInputAction.search,
                      changed: (text) {
                        top();
                        tasks.search(text);
                      },
                    ),
                    const SizedBox(height: 14),
                    Segments(
                      width: 260,
                      names: const ['All', 'Open', 'Done'],
                      choice: tasks.filter,
                      pick: (i) {
                        top();
                        tasks.show(i);
                      },
                    ),
                  ],
                ),
              ),
              Container(height: 1, color: ink.border),
              Expanded(
                child: tasks.rows.isEmpty
                    ? Align(
                        alignment: Alignment.topLeft,
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text('Nothing here.', style: TextStyle(color: ink.muted)),
                        ),
                      )
                    : ListView.builder(
                        controller: scroll,
                        padding: EdgeInsets.zero,
                        itemExtent: rowHeight,
                        itemCount: tasks.rows.length,
                        itemBuilder: (context, n) => TaskRow(tasks: tasks, i: tasks.rows[n]),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class TaskRow extends StatelessWidget {
  const TaskRow({super.key, required this.tasks, required this.i});

  final Tasks tasks;
  final int i;

  @override
  Widget build(BuildContext context) {
    final ink = Ink.of(context);
    final done = tasks.done[i];
    return InkWell(
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TaskPage(tasks: tasks, i: i))),
      child: Padding(
        padding: const EdgeInsets.only(left: 8, right: 20),
        child: Row(
          children: [
            Semantics(
              checked: done,
              label: 'Done',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => tasks.toggle(i),
                child: SizedBox(
                  width: 44,
                  height: rowHeight,
                  child: Center(
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: done ? Ink.accent : null,
                        border: done ? null : Border.all(color: ink.subtle, width: 1.5),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                tasks.title(i),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: done ? ink.muted : ink.text),
              ),
            ),
            Text('${i + 1}', style: TextStyle(fontSize: 13, color: ink.muted)),
          ],
        ),
      ),
    );
  }
}

/// The page to write a new task on.
class NewTask extends StatefulWidget {
  const NewTask({super.key, required this.add});

  final void Function(String) add;

  @override
  State<NewTask> createState() => _NewTaskState();
}

class _NewTaskState extends State<NewTask> {
  final draft = TextEditingController();

  @override
  void dispose() {
    draft.dispose();
    super.dispose();
  }

  void add() {
    final name = draft.text.trim();
    if (name.isEmpty) return;
    widget.add(name);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Sheet(
    title: 'New task',
    pad: 20,
    gap: 14,
    children: [
      Field(controller: draft, hint: 'What needs to be done?', focus: true, entered: add),
      Button(label: 'Add', press: add, main: true),
      Text('It is still there after you close the app.', style: TextStyle(color: Ink.of(context).muted)),
    ],
  );
}

/// The page of one task.
class TaskPage extends StatefulWidget {
  const TaskPage({super.key, required this.tasks, required this.i});

  final Tasks tasks;
  final int i;

  @override
  State<TaskPage> createState() => _TaskPageState();
}

class _TaskPageState extends State<TaskPage> {
  late final note = TextEditingController(text: widget.tasks.note(widget.i));

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.tasks,
    builder: (context, _) {
      final (tasks, i) = (widget.tasks, widget.i);
      final done = tasks.done[i];
      return Sheet(
        title: 'Task ${i + 1}',
        pad: 24,
        gap: 12,
        children: [
          Text(tasks.title(i), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600)),
          Text(done ? 'Done' : 'Still open', style: TextStyle(color: Ink.of(context).muted)),
          Field(controller: note, hint: 'Add a note', lines: 4, changed: (text) => tasks.write(i, text)),
          Button(label: done ? 'Open it again' : 'Mark as done', press: () => tasks.toggle(i), main: !done),
        ],
      );
    },
  );
}

class Settings extends StatelessWidget {
  const Settings({super.key, required this.tasks});

  final Tasks tasks;

  @override
  Widget build(BuildContext context) => Sheet(
    title: 'Settings',
    pad: 20,
    gap: 16,
    children: [
      Row(
        children: [
          const Text('Colours'),
          const Spacer(),
          Segments(
            width: 230,
            names: const ['Device', 'Light', 'Dark'],
            choice: tasks.look.index,
            pick: (i) => tasks.colours(ThemeMode.values[i]),
          ),
        ],
      ),
      ListenableBuilder(
        listenable: tasks,
        builder: (context, _) =>
            Text('${tasks.done.length} tasks, drawn by Flutter.', style: TextStyle(color: Ink.of(context).muted)),
      ),
    ],
  );
}

/// A page with a title, a back button if another page opened it, and a body that scrolls.
class Sheet extends StatelessWidget {
  const Sheet({super.key, required this.title, required this.pad, required this.gap, required this.children});

  final String title;
  final double pad, gap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ink = Ink.of(context);
    return Material(
      color: ink.bg,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: SizedBox(
                height: apple ? 44 : 56,
                child: Row(
                  children: [
                    if (Navigator.of(context).canPop())
                      Semantics(
                        button: true,
                        label: 'Back',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => Navigator.of(context).pop(),
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: Center(child: Line(apple ? Drawing.chevron : Drawing.arrow, ink.text)),
                          ),
                        ),
                      )
                    else
                      SizedBox(width: apple ? 44 : 4),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        title,
                        textAlign: apple ? TextAlign.center : TextAlign.left,
                        style: TextStyle(fontSize: apple ? 17 : 20, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (apple) const SizedBox(width: 52),
                  ],
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.all(pad),
                children: [
                  for (final (i, child) in children.indexed)
                    Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : gap), child: child),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class Field extends StatelessWidget {
  const Field({
    super.key,
    required this.controller,
    required this.hint,
    this.changed,
    this.entered,
    this.enter,
    this.lines = 1,
    this.focus = false,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? changed;
  final VoidCallback? entered;
  final TextInputAction? enter;
  final int lines;
  final bool focus;

  @override
  Widget build(BuildContext context) {
    final ink = Ink.of(context);
    final edge = OutlineInputBorder(
      borderRadius: BorderRadius.circular(corner),
      borderSide: BorderSide(color: ink.border),
    );
    return Material(
      type: MaterialType.transparency,
      child: SizedBox(
        height: lines == 1 ? tall : null,
        child: TextField(
          controller: controller,
          autofocus: focus,
          minLines: lines,
          maxLines: lines,
          textInputAction: enter,
          onChanged: changed,
          onSubmitted: entered == null ? null : (_) => entered!(),
          style: TextStyle(fontSize: size, color: ink.text),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(fontSize: size, color: ink.muted),
            filled: true,
            fillColor: ink.surface,
            isDense: true,
            constraints: lines == 1 ? BoxConstraints.tightFor(height: tall) : null,
            contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: tall / 4),
            enabledBorder: edge,
            focusedBorder: edge,
          ),
        ),
      ),
    );
  }
}

class Button extends StatelessWidget {
  const Button({super.key, required this.label, required this.press, required this.main});

  final String label;
  final VoidCallback press;
  final bool main;

  @override
  Widget build(BuildContext context) {
    final ink = Ink.of(context);
    return SizedBox(
      height: tall,
      width: double.infinity,
      child: TextButton(
        onPressed: press,
        style: TextButton.styleFrom(
          backgroundColor: main ? Ink.accent : ink.surface,
          foregroundColor: main ? Colors.white : ink.text,
          textStyle: TextStyle(fontSize: size, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(corner),
            side: main ? BorderSide.none : BorderSide(color: ink.border),
          ),
        ),
        child: Text(label),
      ),
    );
  }
}

/// A row of choices with a plate behind the chosen one.
class Segments extends StatelessWidget {
  const Segments({super.key, required this.width, required this.names, required this.choice, required this.pick});

  final double width;
  final List<String> names;
  final int choice;
  final ValueChanged<int> pick;

  @override
  Widget build(BuildContext context) {
    final ink = Ink.of(context);
    final one = (width - 4) / names.length;
    return SizedBox(
      width: width,
      height: 30,
      child: Stack(
        children: [
          AnimatedPositioned(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            left: 2 + choice * one,
            top: 2,
            bottom: 2,
            width: one,
            child: DecoratedBox(
              decoration: BoxDecoration(color: ink.border, borderRadius: BorderRadius.circular(7)),
            ),
          ),
          Row(
            children: [
              const SizedBox(width: 2),
              for (final (i, name) in names.indexed)
                Semantics(
                  button: true,
                  selected: i == choice,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => pick(i),
                    child: SizedBox(
                      width: one,
                      child: Center(
                        child: Text(name, style: TextStyle(fontSize: 12, color: i == choice ? ink.text : ink.muted)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

enum Drawing { list, gear, plus, chevron, arrow }

/// The icons of OneVein, drawn with the same lines.
class Line extends StatelessWidget {
  const Line(this.drawing, this.colour, {super.key, this.size = 24});

  final Drawing drawing;
  final Color colour;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _Pen(drawing, colour));
}

class _Pen extends CustomPainter {
  _Pen(this.drawing, this.colour);

  final Drawing drawing;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final pen = Paint()
      ..color = colour
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void line(double x, double y, double x2, double y2) => canvas.drawLine(Offset(x, y), Offset(x2, y2), pen);
    switch (drawing) {
      case Drawing.list:
        for (final y in [6.0, 12.0, 18.0]) {
          line(9, y, 20, y);
          line(4, y, 5, y);
        }
      case Drawing.gear:
        canvas.drawCircle(const Offset(12, 12), 6, pen);
        canvas.drawCircle(const Offset(12, 12), 2, pen);
        for (var i = 0; i < 8; i++) {
          final a = i * pi / 4;
          line(12 + cos(a) * 6.5, 12 + sin(a) * 6.5, 12 + cos(a) * 9, 12 + sin(a) * 9);
        }
      case Drawing.plus:
        line(12, 5, 12, 19);
        line(5, 12, 19, 12);
      case Drawing.chevron:
        canvas.drawPath(Path()..addPolygon(const [Offset(15, 5), Offset(8, 12), Offset(15, 19)], false), pen);
      case Drawing.arrow:
        line(4, 12, 20, 12);
        canvas.drawPath(Path()..addPolygon(const [Offset(11, 5), Offset(4, 12), Offset(11, 19)], false), pen);
    }
  }

  @override
  bool shouldRepaint(_Pen old) => old.drawing != drawing || old.colour != colour;
}
