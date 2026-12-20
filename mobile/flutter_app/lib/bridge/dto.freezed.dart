// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'dto.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$BridgeEvent {

 String get downloadId;
/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BridgeEventCopyWith<BridgeEvent> get copyWith => _$BridgeEventCopyWithImpl<BridgeEvent>(this as BridgeEvent, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as BridgeEvent;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is BridgeEvent&&(identical(other.downloadId, _this.downloadId) || other.downloadId == _this.downloadId));
}


@override
int get hashCode {
  final _this = this as BridgeEvent;
  return Object.hash(runtimeType,_this.downloadId);
}

@override
String toString() {
  final _this = this as BridgeEvent;
  return 'BridgeEvent(downloadId: ${_this.downloadId})';
}


}

/// @nodoc
abstract mixin class $BridgeEventCopyWith<$Res>  {
  factory $BridgeEventCopyWith(BridgeEvent value, $Res Function(BridgeEvent) _then) = _$BridgeEventCopyWithImpl;
@useResult
$Res call({
 String downloadId
});




}
/// @nodoc
class _$BridgeEventCopyWithImpl<$Res>
    implements $BridgeEventCopyWith<$Res> {
  _$BridgeEventCopyWithImpl(this._self, this._then);

  final BridgeEvent _self;
  final $Res Function(BridgeEvent) _then;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? downloadId = null,}) {
  return _then(_self.copyWith(
downloadId: null == downloadId ? _self.downloadId : downloadId // ignore: cast_nullable_to_non_nullable
as String,
  ));
}

}


/// Adds pattern-matching-related methods to [BridgeEvent].
extension BridgeEventPatterns on BridgeEvent {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( BridgeEvent_Started value)?  started,TResult Function( BridgeEvent_Progress value)?  progress,TResult Function( BridgeEvent_Paused value)?  paused,TResult Function( BridgeEvent_Resumed value)?  resumed,TResult Function( BridgeEvent_Retrying value)?  retrying,TResult Function( BridgeEvent_Completed value)?  completed,TResult Function( BridgeEvent_Failed value)?  failed,TResult Function( BridgeEvent_Cancelled value)?  cancelled,required TResult orElse(),}){
final _that = this;
switch (_that) {
case BridgeEvent_Started() when started != null:
return started(_that);case BridgeEvent_Progress() when progress != null:
return progress(_that);case BridgeEvent_Paused() when paused != null:
return paused(_that);case BridgeEvent_Resumed() when resumed != null:
return resumed(_that);case BridgeEvent_Retrying() when retrying != null:
return retrying(_that);case BridgeEvent_Completed() when completed != null:
return completed(_that);case BridgeEvent_Failed() when failed != null:
return failed(_that);case BridgeEvent_Cancelled() when cancelled != null:
return cancelled(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( BridgeEvent_Started value)  started,required TResult Function( BridgeEvent_Progress value)  progress,required TResult Function( BridgeEvent_Paused value)  paused,required TResult Function( BridgeEvent_Resumed value)  resumed,required TResult Function( BridgeEvent_Retrying value)  retrying,required TResult Function( BridgeEvent_Completed value)  completed,required TResult Function( BridgeEvent_Failed value)  failed,required TResult Function( BridgeEvent_Cancelled value)  cancelled,}){
final _that = this;
switch (_that) {
case BridgeEvent_Started():
return started(_that);case BridgeEvent_Progress():
return progress(_that);case BridgeEvent_Paused():
return paused(_that);case BridgeEvent_Resumed():
return resumed(_that);case BridgeEvent_Retrying():
return retrying(_that);case BridgeEvent_Completed():
return completed(_that);case BridgeEvent_Failed():
return failed(_that);case BridgeEvent_Cancelled():
return cancelled(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( BridgeEvent_Started value)?  started,TResult? Function( BridgeEvent_Progress value)?  progress,TResult? Function( BridgeEvent_Paused value)?  paused,TResult? Function( BridgeEvent_Resumed value)?  resumed,TResult? Function( BridgeEvent_Retrying value)?  retrying,TResult? Function( BridgeEvent_Completed value)?  completed,TResult? Function( BridgeEvent_Failed value)?  failed,TResult? Function( BridgeEvent_Cancelled value)?  cancelled,}){
final _that = this;
switch (_that) {
case BridgeEvent_Started() when started != null:
return started(_that);case BridgeEvent_Progress() when progress != null:
return progress(_that);case BridgeEvent_Paused() when paused != null:
return paused(_that);case BridgeEvent_Resumed() when resumed != null:
return resumed(_that);case BridgeEvent_Retrying() when retrying != null:
return retrying(_that);case BridgeEvent_Completed() when completed != null:
return completed(_that);case BridgeEvent_Failed() when failed != null:
return failed(_that);case BridgeEvent_Cancelled() when cancelled != null:
return cancelled(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String downloadId)?  started,TResult Function( String downloadId,  BigInt downloaded,  BigInt total,  BigInt speedBps)?  progress,TResult Function( String downloadId)?  paused,TResult Function( String downloadId)?  resumed,TResult Function( String downloadId,  int attempt,  BigInt delayMs,  String error)?  retrying,TResult Function( String downloadId)?  completed,TResult Function( String downloadId,  String error)?  failed,TResult Function( String downloadId)?  cancelled,required TResult orElse(),}) {final _that = this;
switch (_that) {
case BridgeEvent_Started() when started != null:
return started(_that.downloadId);case BridgeEvent_Progress() when progress != null:
return progress(_that.downloadId,_that.downloaded,_that.total,_that.speedBps);case BridgeEvent_Paused() when paused != null:
return paused(_that.downloadId);case BridgeEvent_Resumed() when resumed != null:
return resumed(_that.downloadId);case BridgeEvent_Retrying() when retrying != null:
return retrying(_that.downloadId,_that.attempt,_that.delayMs,_that.error);case BridgeEvent_Completed() when completed != null:
return completed(_that.downloadId);case BridgeEvent_Failed() when failed != null:
return failed(_that.downloadId,_that.error);case BridgeEvent_Cancelled() when cancelled != null:
return cancelled(_that.downloadId);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String downloadId)  started,required TResult Function( String downloadId,  BigInt downloaded,  BigInt total,  BigInt speedBps)  progress,required TResult Function( String downloadId)  paused,required TResult Function( String downloadId)  resumed,required TResult Function( String downloadId,  int attempt,  BigInt delayMs,  String error)  retrying,required TResult Function( String downloadId)  completed,required TResult Function( String downloadId,  String error)  failed,required TResult Function( String downloadId)  cancelled,}) {final _that = this;
switch (_that) {
case BridgeEvent_Started():
return started(_that.downloadId);case BridgeEvent_Progress():
return progress(_that.downloadId,_that.downloaded,_that.total,_that.speedBps);case BridgeEvent_Paused():
return paused(_that.downloadId);case BridgeEvent_Resumed():
return resumed(_that.downloadId);case BridgeEvent_Retrying():
return retrying(_that.downloadId,_that.attempt,_that.delayMs,_that.error);case BridgeEvent_Completed():
return completed(_that.downloadId);case BridgeEvent_Failed():
return failed(_that.downloadId,_that.error);case BridgeEvent_Cancelled():
return cancelled(_that.downloadId);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String downloadId)?  started,TResult? Function( String downloadId,  BigInt downloaded,  BigInt total,  BigInt speedBps)?  progress,TResult? Function( String downloadId)?  paused,TResult? Function( String downloadId)?  resumed,TResult? Function( String downloadId,  int attempt,  BigInt delayMs,  String error)?  retrying,TResult? Function( String downloadId)?  completed,TResult? Function( String downloadId,  String error)?  failed,TResult? Function( String downloadId)?  cancelled,}) {final _that = this;
switch (_that) {
case BridgeEvent_Started() when started != null:
return started(_that.downloadId);case BridgeEvent_Progress() when progress != null:
return progress(_that.downloadId,_that.downloaded,_that.total,_that.speedBps);case BridgeEvent_Paused() when paused != null:
return paused(_that.downloadId);case BridgeEvent_Resumed() when resumed != null:
return resumed(_that.downloadId);case BridgeEvent_Retrying() when retrying != null:
return retrying(_that.downloadId,_that.attempt,_that.delayMs,_that.error);case BridgeEvent_Completed() when completed != null:
return completed(_that.downloadId);case BridgeEvent_Failed() when failed != null:
return failed(_that.downloadId,_that.error);case BridgeEvent_Cancelled() when cancelled != null:
return cancelled(_that.downloadId);case _:
  return null;

}
}

}

/// @nodoc


class BridgeEvent_Started extends BridgeEvent {
  const BridgeEvent_Started({required this.downloadId}): super._();
  

@override final  String downloadId;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BridgeEvent_StartedCopyWith<BridgeEvent_Started> get copyWith => _$BridgeEvent_StartedCopyWithImpl<BridgeEvent_Started>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is BridgeEvent_Started&&(identical(other.downloadId, downloadId) || other.downloadId == downloadId));
}


@override
int get hashCode {
    return Object.hash(runtimeType,downloadId);
}

@override
String toString() {
    return 'BridgeEvent.started(downloadId: $downloadId)';
}


}

/// @nodoc
abstract mixin class $BridgeEvent_StartedCopyWith<$Res> implements $BridgeEventCopyWith<$Res> {
  factory $BridgeEvent_StartedCopyWith(BridgeEvent_Started value, $Res Function(BridgeEvent_Started) _then) = _$BridgeEvent_StartedCopyWithImpl;
@override @useResult
$Res call({
 String downloadId
});




}
/// @nodoc
class _$BridgeEvent_StartedCopyWithImpl<$Res>
    implements $BridgeEvent_StartedCopyWith<$Res> {
  _$BridgeEvent_StartedCopyWithImpl(this._self, this._then);

  final BridgeEvent_Started _self;
  final $Res Function(BridgeEvent_Started) _then;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? downloadId = null,}) {
  return _then(BridgeEvent_Started(
downloadId: null == downloadId ? _self.downloadId : downloadId // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class BridgeEvent_Progress extends BridgeEvent {
  const BridgeEvent_Progress({required this.downloadId, required this.downloaded, required this.total, required this.speedBps}): super._();
  

@override final  String downloadId;
 final  BigInt downloaded;
 final  BigInt total;
 final  BigInt speedBps;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BridgeEvent_ProgressCopyWith<BridgeEvent_Progress> get copyWith => _$BridgeEvent_ProgressCopyWithImpl<BridgeEvent_Progress>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is BridgeEvent_Progress&&(identical(other.downloadId, downloadId) || other.downloadId == downloadId)&&(identical(other.downloaded, downloaded) || other.downloaded == downloaded)&&(identical(other.total, total) || other.total == total)&&(identical(other.speedBps, speedBps) || other.speedBps == speedBps));
}


@override
int get hashCode {
    return Object.hash(runtimeType,downloadId,downloaded,total,speedBps);
}

@override
String toString() {
    return 'BridgeEvent.progress(downloadId: $downloadId, downloaded: $downloaded, total: $total, speedBps: $speedBps)';
}


}

/// @nodoc
abstract mixin class $BridgeEvent_ProgressCopyWith<$Res> implements $BridgeEventCopyWith<$Res> {
  factory $BridgeEvent_ProgressCopyWith(BridgeEvent_Progress value, $Res Function(BridgeEvent_Progress) _then) = _$BridgeEvent_ProgressCopyWithImpl;
@override @useResult
$Res call({
 String downloadId, BigInt downloaded, BigInt total, BigInt speedBps
});




}
/// @nodoc
class _$BridgeEvent_ProgressCopyWithImpl<$Res>
    implements $BridgeEvent_ProgressCopyWith<$Res> {
  _$BridgeEvent_ProgressCopyWithImpl(this._self, this._then);

  final BridgeEvent_Progress _self;
  final $Res Function(BridgeEvent_Progress) _then;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? downloadId = null,Object? downloaded = null,Object? total = null,Object? speedBps = null,}) {
  return _then(BridgeEvent_Progress(
downloadId: null == downloadId ? _self.downloadId : downloadId // ignore: cast_nullable_to_non_nullable
as String,downloaded: null == downloaded ? _self.downloaded : downloaded // ignore: cast_nullable_to_non_nullable
as BigInt,total: null == total ? _self.total : total // ignore: cast_nullable_to_non_nullable
as BigInt,speedBps: null == speedBps ? _self.speedBps : speedBps // ignore: cast_nullable_to_non_nullable
as BigInt,
  ));
}


}

/// @nodoc


class BridgeEvent_Paused extends BridgeEvent {
  const BridgeEvent_Paused({required this.downloadId}): super._();
  

@override final  String downloadId;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BridgeEvent_PausedCopyWith<BridgeEvent_Paused> get copyWith => _$BridgeEvent_PausedCopyWithImpl<BridgeEvent_Paused>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is BridgeEvent_Paused&&(identical(other.downloadId, downloadId) || other.downloadId == downloadId));
}


@override
int get hashCode {
    return Object.hash(runtimeType,downloadId);
}

@override
String toString() {
    return 'BridgeEvent.paused(downloadId: $downloadId)';
}


}

/// @nodoc
abstract mixin class $BridgeEvent_PausedCopyWith<$Res> implements $BridgeEventCopyWith<$Res> {
  factory $BridgeEvent_PausedCopyWith(BridgeEvent_Paused value, $Res Function(BridgeEvent_Paused) _then) = _$BridgeEvent_PausedCopyWithImpl;
@override @useResult
$Res call({
 String downloadId
});




}
/// @nodoc
class _$BridgeEvent_PausedCopyWithImpl<$Res>
    implements $BridgeEvent_PausedCopyWith<$Res> {
  _$BridgeEvent_PausedCopyWithImpl(this._self, this._then);

  final BridgeEvent_Paused _self;
  final $Res Function(BridgeEvent_Paused) _then;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? downloadId = null,}) {
  return _then(BridgeEvent_Paused(
downloadId: null == downloadId ? _self.downloadId : downloadId // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class BridgeEvent_Resumed extends BridgeEvent {
  const BridgeEvent_Resumed({required this.downloadId}): super._();
  

@override final  String downloadId;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BridgeEvent_ResumedCopyWith<BridgeEvent_Resumed> get copyWith => _$BridgeEvent_ResumedCopyWithImpl<BridgeEvent_Resumed>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is BridgeEvent_Resumed&&(identical(other.downloadId, downloadId) || other.downloadId == downloadId));
}


@override
int get hashCode {
    return Object.hash(runtimeType,downloadId);
}

@override
String toString() {
    return 'BridgeEvent.resumed(downloadId: $downloadId)';
}


}

/// @nodoc
abstract mixin class $BridgeEvent_ResumedCopyWith<$Res> implements $BridgeEventCopyWith<$Res> {
  factory $BridgeEvent_ResumedCopyWith(BridgeEvent_Resumed value, $Res Function(BridgeEvent_Resumed) _then) = _$BridgeEvent_ResumedCopyWithImpl;
@override @useResult
$Res call({
 String downloadId
});




}
/// @nodoc
class _$BridgeEvent_ResumedCopyWithImpl<$Res>
    implements $BridgeEvent_ResumedCopyWith<$Res> {
  _$BridgeEvent_ResumedCopyWithImpl(this._self, this._then);

  final BridgeEvent_Resumed _self;
  final $Res Function(BridgeEvent_Resumed) _then;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? downloadId = null,}) {
  return _then(BridgeEvent_Resumed(
downloadId: null == downloadId ? _self.downloadId : downloadId // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class BridgeEvent_Retrying extends BridgeEvent {
  const BridgeEvent_Retrying({required this.downloadId, required this.attempt, required this.delayMs, required this.error}): super._();
  

@override final  String downloadId;
 final  int attempt;
 final  BigInt delayMs;
 final  String error;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BridgeEvent_RetryingCopyWith<BridgeEvent_Retrying> get copyWith => _$BridgeEvent_RetryingCopyWithImpl<BridgeEvent_Retrying>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is BridgeEvent_Retrying&&(identical(other.downloadId, downloadId) || other.downloadId == downloadId)&&(identical(other.attempt, attempt) || other.attempt == attempt)&&(identical(other.delayMs, delayMs) || other.delayMs == delayMs)&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode {
    return Object.hash(runtimeType,downloadId,attempt,delayMs,error);
}

@override
String toString() {
    return 'BridgeEvent.retrying(downloadId: $downloadId, attempt: $attempt, delayMs: $delayMs, error: $error)';
}


}

/// @nodoc
abstract mixin class $BridgeEvent_RetryingCopyWith<$Res> implements $BridgeEventCopyWith<$Res> {
  factory $BridgeEvent_RetryingCopyWith(BridgeEvent_Retrying value, $Res Function(BridgeEvent_Retrying) _then) = _$BridgeEvent_RetryingCopyWithImpl;
@override @useResult
$Res call({
 String downloadId, int attempt, BigInt delayMs, String error
});




}
/// @nodoc
class _$BridgeEvent_RetryingCopyWithImpl<$Res>
    implements $BridgeEvent_RetryingCopyWith<$Res> {
  _$BridgeEvent_RetryingCopyWithImpl(this._self, this._then);

  final BridgeEvent_Retrying _self;
  final $Res Function(BridgeEvent_Retrying) _then;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? downloadId = null,Object? attempt = null,Object? delayMs = null,Object? error = null,}) {
  return _then(BridgeEvent_Retrying(
downloadId: null == downloadId ? _self.downloadId : downloadId // ignore: cast_nullable_to_non_nullable
as String,attempt: null == attempt ? _self.attempt : attempt // ignore: cast_nullable_to_non_nullable
as int,delayMs: null == delayMs ? _self.delayMs : delayMs // ignore: cast_nullable_to_non_nullable
as BigInt,error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class BridgeEvent_Completed extends BridgeEvent {
  const BridgeEvent_Completed({required this.downloadId}): super._();
  

@override final  String downloadId;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BridgeEvent_CompletedCopyWith<BridgeEvent_Completed> get copyWith => _$BridgeEvent_CompletedCopyWithImpl<BridgeEvent_Completed>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is BridgeEvent_Completed&&(identical(other.downloadId, downloadId) || other.downloadId == downloadId));
}


@override
int get hashCode {
    return Object.hash(runtimeType,downloadId);
}

@override
String toString() {
    return 'BridgeEvent.completed(downloadId: $downloadId)';
}


}

/// @nodoc
abstract mixin class $BridgeEvent_CompletedCopyWith<$Res> implements $BridgeEventCopyWith<$Res> {
  factory $BridgeEvent_CompletedCopyWith(BridgeEvent_Completed value, $Res Function(BridgeEvent_Completed) _then) = _$BridgeEvent_CompletedCopyWithImpl;
@override @useResult
$Res call({
 String downloadId
});




}
/// @nodoc
class _$BridgeEvent_CompletedCopyWithImpl<$Res>
    implements $BridgeEvent_CompletedCopyWith<$Res> {
  _$BridgeEvent_CompletedCopyWithImpl(this._self, this._then);

  final BridgeEvent_Completed _self;
  final $Res Function(BridgeEvent_Completed) _then;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? downloadId = null,}) {
  return _then(BridgeEvent_Completed(
downloadId: null == downloadId ? _self.downloadId : downloadId // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class BridgeEvent_Failed extends BridgeEvent {
  const BridgeEvent_Failed({required this.downloadId, required this.error}): super._();
  

@override final  String downloadId;
 final  String error;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BridgeEvent_FailedCopyWith<BridgeEvent_Failed> get copyWith => _$BridgeEvent_FailedCopyWithImpl<BridgeEvent_Failed>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is BridgeEvent_Failed&&(identical(other.downloadId, downloadId) || other.downloadId == downloadId)&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode {
    return Object.hash(runtimeType,downloadId,error);
}

@override
String toString() {
    return 'BridgeEvent.failed(downloadId: $downloadId, error: $error)';
}


}

/// @nodoc
abstract mixin class $BridgeEvent_FailedCopyWith<$Res> implements $BridgeEventCopyWith<$Res> {
  factory $BridgeEvent_FailedCopyWith(BridgeEvent_Failed value, $Res Function(BridgeEvent_Failed) _then) = _$BridgeEvent_FailedCopyWithImpl;
@override @useResult
$Res call({
 String downloadId, String error
});




}
/// @nodoc
class _$BridgeEvent_FailedCopyWithImpl<$Res>
    implements $BridgeEvent_FailedCopyWith<$Res> {
  _$BridgeEvent_FailedCopyWithImpl(this._self, this._then);

  final BridgeEvent_Failed _self;
  final $Res Function(BridgeEvent_Failed) _then;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? downloadId = null,Object? error = null,}) {
  return _then(BridgeEvent_Failed(
downloadId: null == downloadId ? _self.downloadId : downloadId // ignore: cast_nullable_to_non_nullable
as String,error: null == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class BridgeEvent_Cancelled extends BridgeEvent {
  const BridgeEvent_Cancelled({required this.downloadId}): super._();
  

@override final  String downloadId;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BridgeEvent_CancelledCopyWith<BridgeEvent_Cancelled> get copyWith => _$BridgeEvent_CancelledCopyWithImpl<BridgeEvent_Cancelled>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is BridgeEvent_Cancelled&&(identical(other.downloadId, downloadId) || other.downloadId == downloadId));
}


@override
int get hashCode {
    return Object.hash(runtimeType,downloadId);
}

@override
String toString() {
    return 'BridgeEvent.cancelled(downloadId: $downloadId)';
}


}

/// @nodoc
abstract mixin class $BridgeEvent_CancelledCopyWith<$Res> implements $BridgeEventCopyWith<$Res> {
  factory $BridgeEvent_CancelledCopyWith(BridgeEvent_Cancelled value, $Res Function(BridgeEvent_Cancelled) _then) = _$BridgeEvent_CancelledCopyWithImpl;
@override @useResult
$Res call({
 String downloadId
});




}
/// @nodoc
class _$BridgeEvent_CancelledCopyWithImpl<$Res>
    implements $BridgeEvent_CancelledCopyWith<$Res> {
  _$BridgeEvent_CancelledCopyWithImpl(this._self, this._then);

  final BridgeEvent_Cancelled _self;
  final $Res Function(BridgeEvent_Cancelled) _then;

/// Create a copy of BridgeEvent
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? downloadId = null,}) {
  return _then(BridgeEvent_Cancelled(
downloadId: null == downloadId ? _self.downloadId : downloadId // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc
mixin _$BridgeSchedule {





@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is BridgeSchedule);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
    return 'BridgeSchedule()';
}


}

/// @nodoc
class $BridgeScheduleCopyWith<$Res>  {
$BridgeScheduleCopyWith(BridgeSchedule _, $Res Function(BridgeSchedule) __);
}


/// Adds pattern-matching-related methods to [BridgeSchedule].
extension BridgeSchedulePatterns on BridgeSchedule {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( BridgeSchedule_Immediate value)?  immediate,TResult Function( BridgeSchedule_Daily value)?  daily,TResult Function( BridgeSchedule_Once value)?  once,required TResult orElse(),}){
final _that = this;
switch (_that) {
case BridgeSchedule_Immediate() when immediate != null:
return immediate(_that);case BridgeSchedule_Daily() when daily != null:
return daily(_that);case BridgeSchedule_Once() when once != null:
return once(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( BridgeSchedule_Immediate value)  immediate,required TResult Function( BridgeSchedule_Daily value)  daily,required TResult Function( BridgeSchedule_Once value)  once,}){
final _that = this;
switch (_that) {
case BridgeSchedule_Immediate():
return immediate(_that);case BridgeSchedule_Daily():
return daily(_that);case BridgeSchedule_Once():
return once(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( BridgeSchedule_Immediate value)?  immediate,TResult? Function( BridgeSchedule_Daily value)?  daily,TResult? Function( BridgeSchedule_Once value)?  once,}){
final _that = this;
switch (_that) {
case BridgeSchedule_Immediate() when immediate != null:
return immediate(_that);case BridgeSchedule_Daily() when daily != null:
return daily(_that);case BridgeSchedule_Once() when once != null:
return once(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  immediate,TResult Function( int hour,  int minute)?  daily,TResult Function( String at)?  once,required TResult orElse(),}) {final _that = this;
switch (_that) {
case BridgeSchedule_Immediate() when immediate != null:
return immediate();case BridgeSchedule_Daily() when daily != null:
return daily(_that.hour,_that.minute);case BridgeSchedule_Once() when once != null:
return once(_that.at);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  immediate,required TResult Function( int hour,  int minute)  daily,required TResult Function( String at)  once,}) {final _that = this;
switch (_that) {
case BridgeSchedule_Immediate():
return immediate();case BridgeSchedule_Daily():
return daily(_that.hour,_that.minute);case BridgeSchedule_Once():
return once(_that.at);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  immediate,TResult? Function( int hour,  int minute)?  daily,TResult? Function( String at)?  once,}) {final _that = this;
switch (_that) {
case BridgeSchedule_Immediate() when immediate != null:
return immediate();case BridgeSchedule_Daily() when daily != null:
return daily(_that.hour,_that.minute);case BridgeSchedule_Once() when once != null:
return once(_that.at);case _:
  return null;

}
}

}

/// @nodoc


class BridgeSchedule_Immediate extends BridgeSchedule {
  const BridgeSchedule_Immediate(): super._();
  






@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is BridgeSchedule_Immediate);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
    return 'BridgeSchedule.immediate()';
}


}




/// @nodoc


class BridgeSchedule_Daily extends BridgeSchedule {
  const BridgeSchedule_Daily({required this.hour, required this.minute}): super._();
  

 final  int hour;
 final  int minute;

/// Create a copy of BridgeSchedule
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BridgeSchedule_DailyCopyWith<BridgeSchedule_Daily> get copyWith => _$BridgeSchedule_DailyCopyWithImpl<BridgeSchedule_Daily>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is BridgeSchedule_Daily&&(identical(other.hour, hour) || other.hour == hour)&&(identical(other.minute, minute) || other.minute == minute));
}


@override
int get hashCode {
    return Object.hash(runtimeType,hour,minute);
}

@override
String toString() {
    return 'BridgeSchedule.daily(hour: $hour, minute: $minute)';
}


}

/// @nodoc
abstract mixin class $BridgeSchedule_DailyCopyWith<$Res> implements $BridgeScheduleCopyWith<$Res> {
  factory $BridgeSchedule_DailyCopyWith(BridgeSchedule_Daily value, $Res Function(BridgeSchedule_Daily) _then) = _$BridgeSchedule_DailyCopyWithImpl;
@useResult
$Res call({
 int hour, int minute
});




}
/// @nodoc
class _$BridgeSchedule_DailyCopyWithImpl<$Res>
    implements $BridgeSchedule_DailyCopyWith<$Res> {
  _$BridgeSchedule_DailyCopyWithImpl(this._self, this._then);

  final BridgeSchedule_Daily _self;
  final $Res Function(BridgeSchedule_Daily) _then;

/// Create a copy of BridgeSchedule
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? hour = null,Object? minute = null,}) {
  return _then(BridgeSchedule_Daily(
hour: null == hour ? _self.hour : hour // ignore: cast_nullable_to_non_nullable
as int,minute: null == minute ? _self.minute : minute // ignore: cast_nullable_to_non_nullable
as int,
  ));
}


}

/// @nodoc


class BridgeSchedule_Once extends BridgeSchedule {
  const BridgeSchedule_Once({required this.at}): super._();
  

 final  String at;

/// Create a copy of BridgeSchedule
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BridgeSchedule_OnceCopyWith<BridgeSchedule_Once> get copyWith => _$BridgeSchedule_OnceCopyWithImpl<BridgeSchedule_Once>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is BridgeSchedule_Once&&(identical(other.at, at) || other.at == at));
}


@override
int get hashCode {
    return Object.hash(runtimeType,at);
}

@override
String toString() {
    return 'BridgeSchedule.once(at: $at)';
}


}

/// @nodoc
abstract mixin class $BridgeSchedule_OnceCopyWith<$Res> implements $BridgeScheduleCopyWith<$Res> {
  factory $BridgeSchedule_OnceCopyWith(BridgeSchedule_Once value, $Res Function(BridgeSchedule_Once) _then) = _$BridgeSchedule_OnceCopyWithImpl;
@useResult
$Res call({
 String at
});




}
/// @nodoc
class _$BridgeSchedule_OnceCopyWithImpl<$Res>
    implements $BridgeSchedule_OnceCopyWith<$Res> {
  _$BridgeSchedule_OnceCopyWithImpl(this._self, this._then);

  final BridgeSchedule_Once _self;
  final $Res Function(BridgeSchedule_Once) _then;

/// Create a copy of BridgeSchedule
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? at = null,}) {
  return _then(BridgeSchedule_Once(
at: null == at ? _self.at : at // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

// dart format on
