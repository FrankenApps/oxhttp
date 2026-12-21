// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'web_socket.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$OxWebSocketEvent {





@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is OxWebSocketEvent);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
    return 'OxWebSocketEvent()';
}


}

/// @nodoc
class $OxWebSocketEventCopyWith<$Res>  {
$OxWebSocketEventCopyWith(OxWebSocketEvent _, $Res Function(OxWebSocketEvent) __);
}


/// Adds pattern-matching-related methods to [OxWebSocketEvent].
extension OxWebSocketEventPatterns on OxWebSocketEvent {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( OxWebSocketEvent_Message value)?  message,TResult Function( OxWebSocketEvent_Closed value)?  closed,TResult Function( OxWebSocketEvent_Error value)?  error,required TResult orElse(),}){
final _that = this;
switch (_that) {
case OxWebSocketEvent_Message() when message != null:
return message(_that);case OxWebSocketEvent_Closed() when closed != null:
return closed(_that);case OxWebSocketEvent_Error() when error != null:
return error(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( OxWebSocketEvent_Message value)  message,required TResult Function( OxWebSocketEvent_Closed value)  closed,required TResult Function( OxWebSocketEvent_Error value)  error,}){
final _that = this;
switch (_that) {
case OxWebSocketEvent_Message():
return message(_that);case OxWebSocketEvent_Closed():
return closed(_that);case OxWebSocketEvent_Error():
return error(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( OxWebSocketEvent_Message value)?  message,TResult? Function( OxWebSocketEvent_Closed value)?  closed,TResult? Function( OxWebSocketEvent_Error value)?  error,}){
final _that = this;
switch (_that) {
case OxWebSocketEvent_Message() when message != null:
return message(_that);case OxWebSocketEvent_Closed() when closed != null:
return closed(_that);case OxWebSocketEvent_Error() when error != null:
return error(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( OxWebSocketMessage field0)?  message,TResult Function( int code,  String reason)?  closed,TResult Function( OxWebSocketError field0)?  error,required TResult orElse(),}) {final _that = this;
switch (_that) {
case OxWebSocketEvent_Message() when message != null:
return message(_that.field0);case OxWebSocketEvent_Closed() when closed != null:
return closed(_that.code,_that.reason);case OxWebSocketEvent_Error() when error != null:
return error(_that.field0);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( OxWebSocketMessage field0)  message,required TResult Function( int code,  String reason)  closed,required TResult Function( OxWebSocketError field0)  error,}) {final _that = this;
switch (_that) {
case OxWebSocketEvent_Message():
return message(_that.field0);case OxWebSocketEvent_Closed():
return closed(_that.code,_that.reason);case OxWebSocketEvent_Error():
return error(_that.field0);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( OxWebSocketMessage field0)?  message,TResult? Function( int code,  String reason)?  closed,TResult? Function( OxWebSocketError field0)?  error,}) {final _that = this;
switch (_that) {
case OxWebSocketEvent_Message() when message != null:
return message(_that.field0);case OxWebSocketEvent_Closed() when closed != null:
return closed(_that.code,_that.reason);case OxWebSocketEvent_Error() when error != null:
return error(_that.field0);case _:
  return null;

}
}

}

/// @nodoc


class OxWebSocketEvent_Message extends OxWebSocketEvent {
  const OxWebSocketEvent_Message(this.field0): super._();
  

 final  OxWebSocketMessage field0;

/// Create a copy of OxWebSocketEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OxWebSocketEvent_MessageCopyWith<OxWebSocketEvent_Message> get copyWith => _$OxWebSocketEvent_MessageCopyWithImpl<OxWebSocketEvent_Message>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is OxWebSocketEvent_Message&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode {
    return Object.hash(runtimeType,field0);
}

@override
String toString() {
    return 'OxWebSocketEvent.message(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $OxWebSocketEvent_MessageCopyWith<$Res> implements $OxWebSocketEventCopyWith<$Res> {
  factory $OxWebSocketEvent_MessageCopyWith(OxWebSocketEvent_Message value, $Res Function(OxWebSocketEvent_Message) _then) = _$OxWebSocketEvent_MessageCopyWithImpl;
@useResult
$Res call({
 OxWebSocketMessage field0
});


$OxWebSocketMessageCopyWith<$Res> get field0;

}
/// @nodoc
class _$OxWebSocketEvent_MessageCopyWithImpl<$Res>
    implements $OxWebSocketEvent_MessageCopyWith<$Res> {
  _$OxWebSocketEvent_MessageCopyWithImpl(this._self, this._then);

  final OxWebSocketEvent_Message _self;
  final $Res Function(OxWebSocketEvent_Message) _then;

/// Create a copy of OxWebSocketEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(OxWebSocketEvent_Message(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as OxWebSocketMessage,
  ));
}

/// Create a copy of OxWebSocketEvent
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$OxWebSocketMessageCopyWith<$Res> get field0 {
  
  return $OxWebSocketMessageCopyWith<$Res>(_self.field0, (value) {
    return _then(_self.copyWith(field0: value));
  });
}
}

/// @nodoc


class OxWebSocketEvent_Closed extends OxWebSocketEvent {
  const OxWebSocketEvent_Closed({required this.code, required this.reason}): super._();
  

/// The close code; 1000 if the close frame had none.
 final  int code;
/// The close reason, possibly empty.
 final  String reason;

/// Create a copy of OxWebSocketEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OxWebSocketEvent_ClosedCopyWith<OxWebSocketEvent_Closed> get copyWith => _$OxWebSocketEvent_ClosedCopyWithImpl<OxWebSocketEvent_Closed>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is OxWebSocketEvent_Closed&&(identical(other.code, code) || other.code == code)&&(identical(other.reason, reason) || other.reason == reason));
}


@override
int get hashCode {
    return Object.hash(runtimeType,code,reason);
}

@override
String toString() {
    return 'OxWebSocketEvent.closed(code: $code, reason: $reason)';
}


}

/// @nodoc
abstract mixin class $OxWebSocketEvent_ClosedCopyWith<$Res> implements $OxWebSocketEventCopyWith<$Res> {
  factory $OxWebSocketEvent_ClosedCopyWith(OxWebSocketEvent_Closed value, $Res Function(OxWebSocketEvent_Closed) _then) = _$OxWebSocketEvent_ClosedCopyWithImpl;
@useResult
$Res call({
 int code, String reason
});




}
/// @nodoc
class _$OxWebSocketEvent_ClosedCopyWithImpl<$Res>
    implements $OxWebSocketEvent_ClosedCopyWith<$Res> {
  _$OxWebSocketEvent_ClosedCopyWithImpl(this._self, this._then);

  final OxWebSocketEvent_Closed _self;
  final $Res Function(OxWebSocketEvent_Closed) _then;

/// Create a copy of OxWebSocketEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? code = null,Object? reason = null,}) {
  return _then(OxWebSocketEvent_Closed(
code: null == code ? _self.code : code // ignore: cast_nullable_to_non_nullable
as int,reason: null == reason ? _self.reason : reason // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class OxWebSocketEvent_Error extends OxWebSocketEvent {
  const OxWebSocketEvent_Error(this.field0): super._();
  

 final  OxWebSocketError field0;

/// Create a copy of OxWebSocketEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OxWebSocketEvent_ErrorCopyWith<OxWebSocketEvent_Error> get copyWith => _$OxWebSocketEvent_ErrorCopyWithImpl<OxWebSocketEvent_Error>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is OxWebSocketEvent_Error&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode {
    return Object.hash(runtimeType,field0);
}

@override
String toString() {
    return 'OxWebSocketEvent.error(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $OxWebSocketEvent_ErrorCopyWith<$Res> implements $OxWebSocketEventCopyWith<$Res> {
  factory $OxWebSocketEvent_ErrorCopyWith(OxWebSocketEvent_Error value, $Res Function(OxWebSocketEvent_Error) _then) = _$OxWebSocketEvent_ErrorCopyWithImpl;
@useResult
$Res call({
 OxWebSocketError field0
});




}
/// @nodoc
class _$OxWebSocketEvent_ErrorCopyWithImpl<$Res>
    implements $OxWebSocketEvent_ErrorCopyWith<$Res> {
  _$OxWebSocketEvent_ErrorCopyWithImpl(this._self, this._then);

  final OxWebSocketEvent_Error _self;
  final $Res Function(OxWebSocketEvent_Error) _then;

/// Create a copy of OxWebSocketEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(OxWebSocketEvent_Error(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as OxWebSocketError,
  ));
}


}

/// @nodoc
mixin _$OxWebSocketMessage {

 Object get field0;



@override
bool operator ==(Object other) {
  final _this = this as OxWebSocketMessage;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is OxWebSocketMessage&&const DeepCollectionEquality().equals(other.field0, _this.field0));
}


@override
int get hashCode {
  final _this = this as OxWebSocketMessage;
  return Object.hash(runtimeType,const DeepCollectionEquality().hash(_this.field0));
}

@override
String toString() {
  final _this = this as OxWebSocketMessage;
  return 'OxWebSocketMessage(field0: ${_this.field0})';
}


}

/// @nodoc
class $OxWebSocketMessageCopyWith<$Res>  {
$OxWebSocketMessageCopyWith(OxWebSocketMessage _, $Res Function(OxWebSocketMessage) __);
}


/// Adds pattern-matching-related methods to [OxWebSocketMessage].
extension OxWebSocketMessagePatterns on OxWebSocketMessage {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( OxWebSocketMessage_Text value)?  text,TResult Function( OxWebSocketMessage_Binary value)?  binary,required TResult orElse(),}){
final _that = this;
switch (_that) {
case OxWebSocketMessage_Text() when text != null:
return text(_that);case OxWebSocketMessage_Binary() when binary != null:
return binary(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( OxWebSocketMessage_Text value)  text,required TResult Function( OxWebSocketMessage_Binary value)  binary,}){
final _that = this;
switch (_that) {
case OxWebSocketMessage_Text():
return text(_that);case OxWebSocketMessage_Binary():
return binary(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( OxWebSocketMessage_Text value)?  text,TResult? Function( OxWebSocketMessage_Binary value)?  binary,}){
final _that = this;
switch (_that) {
case OxWebSocketMessage_Text() when text != null:
return text(_that);case OxWebSocketMessage_Binary() when binary != null:
return binary(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String field0)?  text,TResult Function( Uint8List field0)?  binary,required TResult orElse(),}) {final _that = this;
switch (_that) {
case OxWebSocketMessage_Text() when text != null:
return text(_that.field0);case OxWebSocketMessage_Binary() when binary != null:
return binary(_that.field0);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String field0)  text,required TResult Function( Uint8List field0)  binary,}) {final _that = this;
switch (_that) {
case OxWebSocketMessage_Text():
return text(_that.field0);case OxWebSocketMessage_Binary():
return binary(_that.field0);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String field0)?  text,TResult? Function( Uint8List field0)?  binary,}) {final _that = this;
switch (_that) {
case OxWebSocketMessage_Text() when text != null:
return text(_that.field0);case OxWebSocketMessage_Binary() when binary != null:
return binary(_that.field0);case _:
  return null;

}
}

}

/// @nodoc


class OxWebSocketMessage_Text extends OxWebSocketMessage {
  const OxWebSocketMessage_Text(this.field0): super._();
  

@override final  String field0;

/// Create a copy of OxWebSocketMessage
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OxWebSocketMessage_TextCopyWith<OxWebSocketMessage_Text> get copyWith => _$OxWebSocketMessage_TextCopyWithImpl<OxWebSocketMessage_Text>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is OxWebSocketMessage_Text&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode {
    return Object.hash(runtimeType,field0);
}

@override
String toString() {
    return 'OxWebSocketMessage.text(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $OxWebSocketMessage_TextCopyWith<$Res> implements $OxWebSocketMessageCopyWith<$Res> {
  factory $OxWebSocketMessage_TextCopyWith(OxWebSocketMessage_Text value, $Res Function(OxWebSocketMessage_Text) _then) = _$OxWebSocketMessage_TextCopyWithImpl;
@useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$OxWebSocketMessage_TextCopyWithImpl<$Res>
    implements $OxWebSocketMessage_TextCopyWith<$Res> {
  _$OxWebSocketMessage_TextCopyWithImpl(this._self, this._then);

  final OxWebSocketMessage_Text _self;
  final $Res Function(OxWebSocketMessage_Text) _then;

/// Create a copy of OxWebSocketMessage
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(OxWebSocketMessage_Text(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class OxWebSocketMessage_Binary extends OxWebSocketMessage {
  const OxWebSocketMessage_Binary(this.field0): super._();
  

@override final  Uint8List field0;

/// Create a copy of OxWebSocketMessage
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$OxWebSocketMessage_BinaryCopyWith<OxWebSocketMessage_Binary> get copyWith => _$OxWebSocketMessage_BinaryCopyWithImpl<OxWebSocketMessage_Binary>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is OxWebSocketMessage_Binary&&const DeepCollectionEquality().equals(other.field0, field0));
}


@override
int get hashCode {
    return Object.hash(runtimeType,const DeepCollectionEquality().hash(field0));
}

@override
String toString() {
    return 'OxWebSocketMessage.binary(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $OxWebSocketMessage_BinaryCopyWith<$Res> implements $OxWebSocketMessageCopyWith<$Res> {
  factory $OxWebSocketMessage_BinaryCopyWith(OxWebSocketMessage_Binary value, $Res Function(OxWebSocketMessage_Binary) _then) = _$OxWebSocketMessage_BinaryCopyWithImpl;
@useResult
$Res call({
 Uint8List field0
});




}
/// @nodoc
class _$OxWebSocketMessage_BinaryCopyWithImpl<$Res>
    implements $OxWebSocketMessage_BinaryCopyWith<$Res> {
  _$OxWebSocketMessage_BinaryCopyWithImpl(this._self, this._then);

  final OxWebSocketMessage_Binary _self;
  final $Res Function(OxWebSocketMessage_Binary) _then;

/// Create a copy of OxWebSocketMessage
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(OxWebSocketMessage_Binary(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as Uint8List,
  ));
}


}

// dart format on
