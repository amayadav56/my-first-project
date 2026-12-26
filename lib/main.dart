import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ExpenseStore.instance.init();
  runApp(const ExpenseApp());
}

class ExpenseStore {
  ExpenseStore._();
  static final instance = ExpenseStore._();
  Database? _db;
  Database get db => _db!;
  Future<void> init() async {
    final base = await getDatabasesPath();
    _db = await openDatabase(p.join(base, 'expense_tracker.db'), version: 2,
      onCreate: (d, v) async {
        await d.execute('''CREATE TABLE projects(
          id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, created_at TEXT NOT NULL)''');
        await d.insert('projects', {'id':'general','name':'General','created_at':DateTime.now().toIso8601String()});
        await d.execute('''CREATE TABLE transactions(
          id TEXT PRIMARY KEY, type TEXT NOT NULL, scope TEXT NOT NULL,
          category TEXT NOT NULL, amount REAL NOT NULL, date TEXT NOT NULL,
          account TEXT NOT NULL, note TEXT NOT NULL,
          project_id TEXT NOT NULL DEFAULT 'general')''');
      },
      onUpgrade: (d, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await d.execute('''CREATE TABLE projects(
            id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, created_at TEXT NOT NULL)''');
          await d.insert('projects', {'id':'general','name':'General','created_at':DateTime.now().toIso8601String()});
          await d.execute("ALTER TABLE transactions ADD COLUMN project_id TEXT NOT NULL DEFAULT 'general'");
        }
      });
  }
  Future<List<Map<String,dynamic>>> all() => db.query('transactions', orderBy: 'date DESC');
  Future<List<Map<String,dynamic>>> allProjects() => db.query('projects', orderBy: 'name COLLATE NOCASE');
  Future<void> addProject(String name) async {
    final clean=name.trim();
    if(clean.isEmpty) throw Exception('Enter a project name');
    await db.insert('projects', {'id':'project_${DateTime.now().microsecondsSinceEpoch}','name':clean,'created_at':DateTime.now().toIso8601String()});
  }
  Future<void> add(Map<String,dynamic> row) async => db.insert('transactions', row, conflictAlgorithm: ConflictAlgorithm.replace);
  Future<void> remove(String id) async => db.delete('transactions', where: 'id=?', whereArgs: [id]);
  Future<int> mergeBackup(Map backup) async {
    var count=0;
    await db.transaction((txn) async {
      final projectIdMap=<String,String>{};
      final incomingProjects=backup['projects'];
      if(incomingProjects is List) {
        for(final raw in incomingProjects) {
          if(raw is! Map || raw['id']==null || raw['name']==null) continue;
          final id=raw['id'].toString();
          final existing=await txn.query('projects',where:'id=?',whereArgs:[id]);
          if(existing.isNotEmpty) { projectIdMap[id]=id; continue; }
          final duplicateName=await txn.query('projects',where:'name=?',whereArgs:[raw['name'].toString()]);
          if(duplicateName.isNotEmpty) {
            projectIdMap[id]=duplicateName.first['id'].toString();
          } else {
            await txn.insert('projects',{'id':id,'name':raw['name'].toString(),'created_at':raw['created_at']?.toString()??DateTime.now().toIso8601String()});
            projectIdMap[id]=id;
          }
        }
      }
      final incoming=backup['transactions'];
      if(incoming is List) {
        for(final raw in incoming) {
          if(raw is! Map) continue;
          final m=Map<String,dynamic>.from(raw);
          if (!m.keys.toSet().containsAll(['id','type','scope','category','amount','date','account','note'])) continue;
          final incomingProject=(m['project_id']??'general').toString();
          m['project_id']=projectIdMap[incomingProject]??incomingProject;
          final project=await txn.query('projects',where:'id=?',whereArgs:[m['project_id']]);
          if(project.isEmpty) m['project_id']='general';
          final existing=await txn.query('transactions', where:'id=?', whereArgs:[m['id']]);
          if (existing.isEmpty) { await txn.insert('transactions',m); count++; }
        }
      }
    });
    return count;
  }
}

class ExpenseApp extends StatelessWidget {
  const ExpenseApp({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    title:'My Expense Tracker', debugShowCheckedModeBanner:false,
    theme:ThemeData(colorScheme:ColorScheme.fromSeed(seedColor:const Color(0xff3157d5)),useMaterial3:true,
      scaffoldBackgroundColor:const Color(0xfff6f7fb), cardTheme:const CardThemeData(elevation:0,color:Colors.white,margin:EdgeInsets.zero)),
    home:const HomePage());
}

class HomePage extends StatefulWidget { const HomePage({super.key}); @override State<HomePage> createState()=>_HomePageState(); }
class _HomePageState extends State<HomePage> {
  List<Map<String,dynamic>> rows=[];
  List<Map<String,dynamic>> projects=[];
  String scope='All';
  String projectFilter='All Projects';
  bool loading=true;
  final money=NumberFormat.currency(locale:'en_IN',symbol:'₹',decimalDigits:2);
  @override void initState(){super.initState(); refresh();}
  Future<void> refresh() async { final r=await ExpenseStore.instance.all(); final p=await ExpenseStore.instance.allProjects(); if(!mounted)return; setState(() { rows=r; projects=p; loading=false; }); }
  List<Map<String,dynamic>> get visible => rows.where((e)=>(scope=='All'||e['scope']==scope)&&(projectFilter=='All Projects'||e['project_id']==projects.firstWhere((p)=>p['name']==projectFilter,orElse:()=>{'id':''})['id'])).toList();
  double sum(String type)=>visible.where((e)=>e['type']==type).fold(0.0,(a,e)=>a+(e['amount'] as num).toDouble());
  Future<void> addEntry() async {
    if(projects.isEmpty) { await refresh(); }
    final result=await showDialog<bool>(context:context,builder:(_)=>EntryDialog(projects:projects));
    if(result==true) refresh();
  }
  Future<void> createProject() async {
    final controller=TextEditingController();
    final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Create project'),
      content:TextField(controller:controller,autofocus:true,textCapitalization:TextCapitalization.words,decoration:const InputDecoration(labelText:'Project name',hintText:'e.g. Office, Home Renovation')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text.trim()),child:const Text('Create'))]));
    controller.dispose();
    if(name==null||name.trim().isEmpty)return;
    try { await ExpenseStore.instance.addProject(name); await refresh(); if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Project "$name" created.'))); }
    catch(e){ if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Could not create project: $e'))); }
  }
  Future<void> backup() async {
    try {
      final data={'app':'My Expense Tracker','version':2,'exportedAt':DateTime.now().toIso8601String(),'projects':await ExpenseStore.instance.allProjects(),'transactions':await ExpenseStore.instance.all()};
      final bytes=Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(data)));
      final path=await FilePicker.saveFile(dialogTitle:'Save expense backup to Google Drive',fileName:'my_expense_backup_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.json',type:FileType.custom,allowedExtensions:['json'],bytes:bytes);
      if(path!=null && mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Backup file saved. Choose Google Drive in the Android save dialog if available.')));
    } catch(e){ if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Backup failed: $e'))); }
  }
  Future<void> restore() async {
    try {
      final pick=await FilePicker.pickFiles(type:FileType.custom,allowedExtensions:['json']);
      if(pick.isEmpty)return;
      final bytes=await pick.first.readAsBytes();
      
      final decoded=jsonDecode(utf8.decode(bytes));
      if(decoded is! Map || decoded['app']!='My Expense Tracker' || decoded['transactions'] is! List) throw Exception('This is not a valid Expense Tracker backup');
      final count=await ExpenseStore.instance.mergeBackup(decoded);
      await refresh();
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Restore complete: $count new transactions merged. Existing records were kept.')));
    } catch(e){ if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Restore failed: $e'))); }
  }
  @override Widget build(BuildContext context){
    final list=visible;
    return Scaffold(
      appBar:AppBar(title:const Text('My Expense Tracker',style:TextStyle(fontWeight:FontWeight.bold)),actions:[
        PopupMenuButton<String>(icon:const Icon(Icons.cloud_sync_outlined),tooltip:'Manual Drive backup / restore',onSelected:(v)=>v=='backup'?backup():restore(),itemBuilder:(_)=>const[
          PopupMenuItem(value:'backup',child:ListTile(leading:Icon(Icons.cloud_upload_outlined),title:Text('Backup to Drive'),contentPadding:EdgeInsets.zero)),
          PopupMenuItem(value:'restore',child:ListTile(leading:Icon(Icons.cloud_download_outlined),title:Text('Restore / merge backup'),contentPadding:EdgeInsets.zero)),
        ])
      ]),
      body:loading?const Center(child:CircularProgressIndicator()):RefreshIndicator(onRefresh:refresh,child:ListView(padding:const EdgeInsets.all(16),children:[
        Container(padding:const EdgeInsets.all(18),decoration:BoxDecoration(gradient:const LinearGradient(colors:[Color(0xff203b83),Color(0xff4775e6)]),borderRadius:BorderRadius.circular(22)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Text('TOTAL BALANCE',style:TextStyle(color:Colors.white70,fontSize:12,letterSpacing:1)),
          const SizedBox(height:8),Text(money.format(sum('income')-sum('expense')),style:const TextStyle(color:Colors.white,fontSize:29,fontWeight:FontWeight.bold)),
          const SizedBox(height:18),Row(children:[_summary('Income',sum('income'),Icons.arrow_downward),const SizedBox(width:24),_summary('Expenses',sum('expense'),Icons.arrow_upward)])
        ])),
        const SizedBox(height:20),
        Row(children:[_filter('All'),const SizedBox(width:8),_filter('Personal'),const SizedBox(width:8),_filter('Business')]),
        const SizedBox(height:18),
        Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[const Text('Projects',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),TextButton.icon(onPressed:createProject,icon:const Icon(Icons.add),label:const Text('New project'))]),
        const SizedBox(height:8),
        SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
          Padding(padding:const EdgeInsets.only(right:8),child:ChoiceChip(label:const Text('All Projects'),selected:projectFilter=='All Projects',onSelected:(_)=>setState(()=>projectFilter='All Projects'))),
          ...projects.map((p)=>Padding(padding:const EdgeInsets.only(right:8),child:ChoiceChip(label:Text(p['name']),selected:projectFilter==p['name'],onSelected:(_)=>setState(()=>projectFilter=p['name']))))
        ])),
        const SizedBox(height:20),
        Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[const Text('Recent transactions',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),Text('${list.length} records',style:TextStyle(color:Colors.grey.shade600))]),
        const SizedBox(height:10),
        if(list.isEmpty) Container(padding:const EdgeInsets.all(28),decoration:BoxDecoration(color:Colors.white,borderRadius:BorderRadius.circular(18)),child:const Column(children:[Icon(Icons.receipt_long_outlined,size:42,color:Colors.grey),SizedBox(height:8),Text('No transactions yet'),Text('Tap + to add your first income or expense.',style:TextStyle(color:Colors.grey))]))
        else ...list.map(_transaction),
        const SizedBox(height:90),
      ])),
      floatingActionButton:FloatingActionButton.extended(onPressed:addEntry,icon:const Icon(Icons.add),label:const Text('Add entry')),
    );
  }
  Widget _summary(String title,double value,IconData icon)=>Row(children:[Icon(icon,color:Colors.white70,size:18),const SizedBox(width:6),Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(title,style:const TextStyle(color:Colors.white70,fontSize:12)),Text(money.format(value),style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w600))])]);
  Widget _filter(String value)=>ChoiceChip(label:Text(value),selected:scope==value,onSelected:(_)=>setState(()=>scope=value));
  Widget _transaction(Map<String,dynamic> e){
    final income=e['type']=='income'; final date=DateTime.tryParse(e['date'])??DateTime.now();
    return Card(margin:const EdgeInsets.only(bottom:9),child:ListTile(leading:CircleAvatar(backgroundColor:income?Colors.green.shade50:Colors.orange.shade50,child:Icon(income?Icons.south_west:Icons.north_east,color:income?Colors.green:Colors.deepOrange)),
      title:Text(e['category'],style:const TextStyle(fontWeight:FontWeight.w600)),subtitle:Text('${e['project_name']??projects.firstWhere((p)=>p['id']==e['project_id'],orElse:()=>{'name':'General'})['name']} • ${e['scope']} • ${DateFormat('dd MMM yyyy').format(date)} • ${e['account']}${(e['note'] as String).isEmpty?'':'\n${e['note']}'}'),
      isThreeLine:(e['note'] as String).isNotEmpty,trailing:Text('${income?'+':'−'}${money.format(e['amount'])}',style:TextStyle(fontWeight:FontWeight.bold,color:income?Colors.green:Colors.deepOrange,fontSize:13)),
      onLongPress:()=>showDialog(context:context,builder:(_)=>AlertDialog(title:const Text('Delete transaction?'),content:const Text('This transaction will be removed from this phone.'),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),TextButton(onPressed:()async{await ExpenseStore.instance.remove(e['id']);if(context.mounted)Navigator.pop(context);refresh();},child:const Text('Delete'))]))));
  }
}

class EntryDialog extends StatefulWidget { final List<Map<String,dynamic>> projects; const EntryDialog({super.key,required this.projects}); @override State<EntryDialog> createState()=>_EntryDialogState(); }
class _EntryDialogState extends State<EntryDialog>{
  final form=GlobalKey<FormState>(); final amount=TextEditingController(); final category=TextEditingController(); final note=TextEditingController();
  String type='expense',scope='Personal',account='UPI'; String? selectedCategory; String? selectedProjectId; DateTime date=DateTime.now(); bool saving=false;
  final expenseCats=['Food','Travel','Rent','Salary','Packaging','Courier','Marketing','Electricity','Shopping','Medical','Other'];
  final incomeCats=['Salary received','Sales','Business income','Refund','Other'];
  @override void dispose(){amount.dispose();category.dispose();note.dispose();super.dispose();}
  Future<void> save()async{
    if(!form.currentState!.validate())return; setState(()=>saving=true);
    final id='${DateTime.now().microsecondsSinceEpoch}_${DateTime.now().millisecondsSinceEpoch%997}';
    if(selectedProjectId==null){setState(()=>saving=false);return;}
    await ExpenseStore.instance.add({'id':id,'type':type,'scope':scope,'category':category.text.trim(),'amount':double.parse(amount.text.trim()),'date':date.toIso8601String(),'account':account,'note':note.text.trim(),'project_id':selectedProjectId});
    if(mounted)Navigator.pop(context,true);
  }
  @override Widget build(BuildContext context)=>AlertDialog(title:const Text('Add transaction'),content:SingleChildScrollView(child:Form(key:form,child:Column(mainAxisSize:MainAxisSize.min,children:[
    const Align(alignment:Alignment.centerLeft,child:Text('First select a project. Every income and expense must be recorded under a project.',style:TextStyle(fontSize:13,color:Colors.blueGrey))),
    const SizedBox(height:10),
    DropdownButtonFormField<String>(value:selectedProjectId,decoration:const InputDecoration(labelText:'Project *',border:OutlineInputBorder(),prefixIcon:Icon(Icons.folder_outlined)),items:widget.projects.map((p)=>DropdownMenuItem<String>(value:p['id'],child:Text(p['name']))).toList(),onChanged:(v)=>setState(()=>selectedProjectId=v),validator:(v)=>v==null?'Please select a project':null),
    const SizedBox(height:14),
    SegmentedButton<String>(segments:const[ButtonSegment(value:'expense',label:Text('Expense'),icon:Icon(Icons.north_east)),ButtonSegment(value:'income',label:Text('Income'),icon:Icon(Icons.south_west))],selected:{type},onSelectionChanged:(s)=>setState(()=>{type=s.first,category.clear()})),
    const SizedBox(height:14),DropdownButtonFormField<String>(value:scope,decoration:const InputDecoration(labelText:'Type',border:OutlineInputBorder()),items:['Personal','Business'].map((s)=>DropdownMenuItem(value:s,child:Text(s))).toList(),onChanged:(v)=>setState(()=>scope=v!)),
    const SizedBox(height:12),TextFormField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),inputFormatters:[FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],decoration:const InputDecoration(labelText:'Amount (₹)',prefixText:'₹ ',border:OutlineInputBorder()),validator:(v){ final n=double.tryParse(v??''); return n==null||n<=0?'Enter a valid amount':null; }),
    const SizedBox(height:12),DropdownButtonFormField<String>(value:selectedCategory,decoration:const InputDecoration(labelText:'Category',border:OutlineInputBorder()),items:(type=='expense'?expenseCats:incomeCats).map((s)=>DropdownMenuItem(value:s,child:Text(s))).toList(),onChanged:(v)=>setState(() { selectedCategory=v; category.text=v??''; })),
    const SizedBox(height:12),DropdownButtonFormField<String>(value:account,decoration:const InputDecoration(labelText:'Payment account',border:OutlineInputBorder()),items:['Cash','Bank','UPI','Credit Card','Other'].map((s)=>DropdownMenuItem(value:s,child:Text(s))).toList(),onChanged:(v)=>account=v!),
    const SizedBox(height:12),TextFormField(controller:note,decoration:const InputDecoration(labelText:'Note (optional)',border:OutlineInputBorder())),
    const SizedBox(height:8),TextButton.icon(onPressed:()async{final d=await showDatePicker(context:context,initialDate:date,firstDate:DateTime(2000),lastDate:DateTime(2100));if(d!=null)setState(()=>date=d);},icon:const Icon(Icons.calendar_today),label:Text(DateFormat('dd MMM yyyy').format(date)))
  ]))),actions:[TextButton(onPressed:saving?null:()=>Navigator.pop(context,false),child:const Text('Cancel')),FilledButton(onPressed:saving||category.text.isEmpty||selectedProjectId==null?null:save,child:saving?const SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2)):const Text('Save'))]);
}
