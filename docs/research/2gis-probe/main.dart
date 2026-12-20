import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dgis_mobile_sdk_full/dgis.dart' as sdk;

Object? val(dynamic v) {
  if(v==null || v is num || v is bool || v is String) return v;
  if(v is Duration) return {'milliseconds':v.inMilliseconds};
  if(v is sdk.RoutePoint) return {'offset_m':v.distance.millimeters/1000};
  if(v is sdk.GeoPoint) return {'lat':v.latitude.value,'lon':v.longitude.value};
  if(v is sdk.RouteLaneSign) return {'lanes':v.lanes.map(val).toList(),'signStartPoint':val(v.signStartPoint),'signPoint':val(v.signPoint),'signEndPoint':val(v.signEndPoint)};
  if(v is sdk.RouteLane) return {'routeManeuver':v.routeManeuver.name,'maneuvers':sdk.RouteLaneManeuver.values.where((x)=>x.rawValue != 0 && v.maneuvers.contains(x)).map((x)=>x.name).toList(),'speedLimit_mps':v.speedLimit,'prohibited':v.prohibited,'onlyPublicTransport':v.onlyPublicTransport};
  if(v is sdk.RouteCamera) return {'purposes':sdk.RouteCameraPurpose.values.where((x)=>x.rawValue != 0 && v.purposes.contains(x)).map((x)=>x.name).toList(),'rangeAgainst_m':v.rangeAgainst.millimeters/1000,'rangeAlong_m':v.rangeAlong.millimeters/1000,'direction':v.direction.name,'maxSpeedLimit_mps':v.maxSpeedLimit,'mobility':v.mobility};
  if(v is sdk.RouteInstruction) return {'roadName':v.roadName,'range_m':v.range.millimeters/1000,'maneuver':sdk.getInstructionManeuver(v.extraInstructionInfo).name};
  if(v is Enum) return v.name;
  return v.toString();
}
Map<String,dynamic> attribute(dynamic a) {
  try {
    final entries=a.entries as List;
    return {'count':entries.length,'entries':entries.take(120).map((dynamic e){
      final m=<String,dynamic>{'point':val(e.point)};
      try {m['value']=val(e.value);} catch(_){}
      try {m['length_m']=e.length.millimeters/1000;} catch(_){}
      return m;
    }).toList()};
  } catch(e) {return {'read_error_type':e.runtimeType.toString()};}
}
void main() {WidgetsFlutterBinding.ensureInitialized(); runApp(const MaterialApp(home:Probe()));}
class Probe extends StatefulWidget {const Probe({super.key}); @override State<Probe> createState()=>_ProbeState();}
class _ProbeState extends State<Probe> {
 String state='Проверка SDK…';
 @override void initState(){super.initState();run();}
 Future<void> run() async {
 final result=<String,dynamic>{'sdk':'14.2.0','retrieved_at_utc':DateTime.now().toUtc().toIso8601String(),'gps_input':'fixed public pilot coordinates; no device GPS','routes':[]};
 Future<void> save() async {final f=File('${Directory.systemTemp.path}/dgis-probe.json');await f.writeAsString(const JsonEncoder.withIndent('  ').convert(result));debugPrint('DGIS_PROBE_SAVED');}
 try {
 final keyContents=await rootBundle.loadString('dgissdk.key');
 final ctx=sdk.DGis.initialize(keySource:sdk.KeySource.fromString(sdk.KeyFromString(keyContents)),dataCollectConsent:sdk.PersonalDataCollectionConsent.denied,logOptions:const sdk.LogOptions(systemLevel:sdk.LogLevel.off,customLevel:sdk.LogLevel.off));
 sdk.TrafficCollector.instance(ctx).trafficCollectingAllowed=false;
 result['initialized']=true;
 final router=sdk.TrafficRouter(ctx,sdk.RouterType.online);
 final od=[ [43.2381943,76.9449783,43.2421729,76.9449367], [43.2416707,76.9376272,43.2424233,76.9465473] ];
 for(final p in od.take(1)){
  final item=<String,dynamic>{'origin':{'lat':p[0],'lon':p[1]},'destination':{'lat':p[2],'lon':p[3]}};
  try {
   final routes=await router.findRoute(sdk.RouteSearchPoint(coordinates:sdk.GeoPoint(latitude:sdk.Latitude(p[0]),longitude:sdk.Longitude(p[1]))),sdk.RouteSearchPoint(coordinates:sdk.GeoPoint(latitude:sdk.Latitude(p[2]),longitude:sdk.Longitude(p[3]))),sdk.RouteSearchOptions.car(const sdk.CarRouteSearchOptions())).value.timeout(const Duration(seconds:40));
   item['alternatives']=routes.length;
   item['data']=routes.map((t){final r=t.route; return {
    'geometry':attribute(r.geometry),'instructions':attribute(r.instructions),'roadNames':attribute(r.roadNames),'lanes':attribute(r.lanes),'maxSpeedLimits':attribute(r.maxSpeedLimits),'carriagewaysWidth':attribute(r.carriagewaysWidth),'roadTypes':attribute(r.roadTypes),'roadSubtypes':attribute(r.roadSubtypes),'roadSurfaces':attribute(r.roadSurfaces),'roadRules':attribute(r.roadRules),'trafficLights':attribute(r.trafficLights),'cameras':attribute(r.cameras),'exitSigns':attribute(r.exitSigns),'humps':attribute(r.humps),'vehicleRestrictedAreas':attribute(r.vehicleRestrictedAreas),'bicycleLanes':attribute(r.bicycleLanes),'obstacles':attribute(r.obstacles),'durations':attribute(t.traffic.durations),'speedColors':attribute(t.traffic.speedColors),'total_duration_ms':t.traffic.durations.duration.inMilliseconds};}).toList();
  } catch(e){item['error_type']=e.runtimeType.toString();item['error']=e.toString().replaceAll(RegExp(r'[A-Za-z0-9_-]{24,}'),'[REDACTED]');}
  (result['routes'] as List).add(item); await save();
 }
 } catch(e){result['error_type']=e.runtimeType.toString();result['error']=e.toString().replaceAll(RegExp(r'[A-Za-z0-9_-]{24,}'),'[REDACTED]');}
 try {result['territories']=sdk.TerritoryManager.instance(sdk.DGis().context).findByPoint(sdk.GeoPoint(latitude:sdk.Latitude(43.24),longitude:sdk.Longitude(76.945))).map((t)=>{'id':t.id,'name':t.info.name,'installed':t.info.installed,'error':t.info.error?.name}).toList();}catch(e){result['territory_error_type']=e.runtimeType.toString();}
 await save();if(mounted)setState(()=>state='Проверка завершена. Результат сохранён локально.');
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('2ГИС · исследование данных')),body:Padding(padding:const EdgeInsets.all(24),child:Text(state)));
}
