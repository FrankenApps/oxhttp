// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'websocket.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$WebsocketEvent {





@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is WebsocketEvent);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
    return 'WebsocketEvent()';
}


}

/// @nodoc
class $WebsocketEventCopyWith<$Res>  {
$WebsocketEventCopyWith(WebsocketEvent _, $Res Function(WebsocketEvent) __);
}


/// Adds pattern-matching-related methods to [WebsocketEvent].
extension WebsocketEventPatterns on WebsocketEvent {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( WebsocketEvent_Message value)?  message,TResult Function( WebsocketEvent_Closed value)?  closed,TResult Function( WebsocketEvent_Error value)?  error,required TResult orElse(),}){
final _that = this;
switch (_that) {
case WebsocketEvent_Message() when message != null:
return message(_that);case WebsocketEvent_Closed() when closed != null:
return closed(_that);case WebsocketEvent_Error() when error != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( WebsocketEvent_Message value)  message,required TResult Function( WebsocketEvent_Closed value)  closed,required TResult Function( WebsocketEvent_Error value)  error,}){
final _that = this;
switch (_that) {
case WebsocketEvent_Message():
return message(_that);case WebsocketEvent_Closed():
return closed(_that);case WebsocketEvent_Error():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( WebsocketEvent_Message value)?  message,TResult? Function( WebsocketEvent_Closed value)?  closed,TResult? Function( WebsocketEvent_Error value)?  error,}){
final _that = this;
switch (_that) {
case WebsocketEvent_Message() when message != null:
return message(_that);case WebsocketEvent_Closed() when closed != null:
return closed(_that);case WebsocketEvent_Error() when error != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( WebsocketMessage field0)?  message,TResult Function( int code,  String reason)?  closed,TResult Function( WebsocketError field0)?  error,required TResult orElse(),}) {final _that = this;
switch (_that) {
case WebsocketEvent_Message() when message != null:
return message(_that.field0);case WebsocketEvent_Closed() when closed != null:
return closed(_that.code,_that.reason);case WebsocketEvent_Error() when error != null:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( WebsocketMessage field0)  message,required TResult Function( int code,  String reason)  closed,required TResult Function( WebsocketError field0)  error,}) {final _that = this;
switch (_that) {
case WebsocketEvent_Message():
return message(_that.field0);case WebsocketEvent_Closed():
return closed(_that.code,_that.reason);case WebsocketEvent_Error():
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( WebsocketMessage field0)?  message,TResult? Function( int code,  String reason)?  closed,TResult? Function( WebsocketError field0)?  error,}) {final _that = this;
switch (_that) {
case WebsocketEvent_Message() when message != null:
return message(_that.field0);case WebsocketEvent_Closed() when closed != null:
return closed(_that.code,_that.reason);case WebsocketEvent_Error() when error != null:
return error(_that.field0);case _:
  return null;

}
}

}

/// @nodoc


class WebsocketEvent_Message extends WebsocketEvent {
  const WebsocketEvent_Message(this.field0): super._();
  

 final  WebsocketMessage field0;

/// Create a copy of WebsocketEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$WebsocketEvent_MessageCopyWith<WebsocketEvent_Message> get copyWith => _$WebsocketEvent_MessageCopyWithImpl<WebsocketEvent_Message>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is WebsocketEvent_Message&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode {
    return Object.hash(runtimeType,field0);
}

@override
String toString() {
    return 'WebsocketEvent.message(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $WebsocketEvent_MessageCopyWith<$Res> implements $WebsocketEventCopyWith<$Res> {
  factory $WebsocketEvent_MessageCopyWith(WebsocketEvent_Message value, $Res Function(WebsocketEvent_Message) _then) = _$WebsocketEvent_MessageCopyWithImpl;
@useResult
$Res call({
 WebsocketMessage field0
});


$WebsocketMessageCopyWith<$Res> get field0;

}
/// @nodoc
class _$WebsocketEvent_MessageCopyWithImpl<$Res>
    implements $WebsocketEvent_MessageCopyWith<$Res> {
  _$WebsocketEvent_MessageCopyWithImpl(this._self, this._then);

  final WebsocketEvent_Message _self;
  final $Res Function(WebsocketEvent_Message) _then;

/// Create a copy of WebsocketEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(WebsocketEvent_Message(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as WebsocketMessage,
  ));
}

/// Create a copy of WebsocketEvent
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$WebsocketMessageCopyWith<$Res> get field0 {
  
  return $WebsocketMessageCopyWith<$Res>(_self.field0, (value) {
    return _then(_self.copyWith(field0: value));
  });
}
}

/// @nodoc


class WebsocketEvent_Closed extends WebsocketEvent {
  const WebsocketEvent_Closed({required this.code, required this.reason}): super._();
  

 final  int code;
 final  String reason;

/// Create a copy of WebsocketEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$WebsocketEvent_ClosedCopyWith<WebsocketEvent_Closed> get copyWith => _$WebsocketEvent_ClosedCopyWithImpl<WebsocketEvent_Closed>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is WebsocketEvent_Closed&&(identical(other.code, code) || other.code == code)&&(identical(other.reason, reason) || other.reason == reason));
}


@override
int get hashCode {
    return Object.hash(runtimeType,code,reason);
}

@override
String toString() {
    return 'WebsocketEvent.closed(code: $code, reason: $reason)';
}


}

/// @nodoc
abstract mixin class $WebsocketEvent_ClosedCopyWith<$Res> implements $WebsocketEventCopyWith<$Res> {
  factory $WebsocketEvent_ClosedCopyWith(WebsocketEvent_Closed value, $Res Function(WebsocketEvent_Closed) _then) = _$WebsocketEvent_ClosedCopyWithImpl;
@useResult
$Res call({
 int code, String reason
});




}
/// @nodoc
class _$WebsocketEvent_ClosedCopyWithImpl<$Res>
    implements $WebsocketEvent_ClosedCopyWith<$Res> {
  _$WebsocketEvent_ClosedCopyWithImpl(this._self, this._then);

  final WebsocketEvent_Closed _self;
  final $Res Function(WebsocketEvent_Closed) _then;

/// Create a copy of WebsocketEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? code = null,Object? reason = null,}) {
  return _then(WebsocketEvent_Closed(
code: null == code ? _self.code : code // ignore: cast_nullable_to_non_nullable
as int,reason: null == reason ? _self.reason : reason // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class WebsocketEvent_Error extends WebsocketEvent {
  const WebsocketEvent_Error(this.field0): super._();
  

 final  WebsocketError field0;

/// Create a copy of WebsocketEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$WebsocketEvent_ErrorCopyWith<WebsocketEvent_Error> get copyWith => _$WebsocketEvent_ErrorCopyWithImpl<WebsocketEvent_Error>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is WebsocketEvent_Error&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode {
    return Object.hash(runtimeType,field0);
}

@override
String toString() {
    return 'WebsocketEvent.error(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $WebsocketEvent_ErrorCopyWith<$Res> implements $WebsocketEventCopyWith<$Res> {
  factory $WebsocketEvent_ErrorCopyWith(WebsocketEvent_Error value, $Res Function(WebsocketEvent_Error) _then) = _$WebsocketEvent_ErrorCopyWithImpl;
@useResult
$Res call({
 WebsocketError field0
});




}
/// @nodoc
class _$WebsocketEvent_ErrorCopyWithImpl<$Res>
    implements $WebsocketEvent_ErrorCopyWith<$Res> {
  _$WebsocketEvent_ErrorCopyWithImpl(this._self, this._then);

  final WebsocketEvent_Error _self;
  final $Res Function(WebsocketEvent_Error) _then;

/// Create a copy of WebsocketEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(WebsocketEvent_Error(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as WebsocketError,
  ));
}


}

/// @nodoc
mixin _$WebsocketMessage {

 Object get field0;



@override
bool operator ==(Object other) {
  final _this = this as WebsocketMessage;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WebsocketMessage&&const DeepCollectionEquality().equals(other.field0, _this.field0));
}


@override
int get hashCode {
  final _this = this as WebsocketMessage;
  return Object.hash(runtimeType,const DeepCollectionEquality().hash(_this.field0));
}

@override
String toString() {
  final _this = this as WebsocketMessage;
  return 'WebsocketMessage(field0: ${_this.field0})';
}


}

/// @nodoc
class $WebsocketMessageCopyWith<$Res>  {
$WebsocketMessageCopyWith(WebsocketMessage _, $Res Function(WebsocketMessage) __);
}


/// Adds pattern-matching-related methods to [WebsocketMessage].
extension WebsocketMessagePatterns on WebsocketMessage {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( WebsocketMessage_Text value)?  text,TResult Function( WebsocketMessage_Binary value)?  binary,required TResult orElse(),}){
final _that = this;
switch (_that) {
case WebsocketMessage_Text() when text != null:
return text(_that);case WebsocketMessage_Binary() when binary != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( WebsocketMessage_Text value)  text,required TResult Function( WebsocketMessage_Binary value)  binary,}){
final _that = this;
switch (_that) {
case WebsocketMessage_Text():
return text(_that);case WebsocketMessage_Binary():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( WebsocketMessage_Text value)?  text,TResult? Function( WebsocketMessage_Binary value)?  binary,}){
final _that = this;
switch (_that) {
case WebsocketMessage_Text() when text != null:
return text(_that);case WebsocketMessage_Binary() when binary != null:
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
case WebsocketMessage_Text() when text != null:
return text(_that.field0);case WebsocketMessage_Binary() when binary != null:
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
case WebsocketMessage_Text():
return text(_that.field0);case WebsocketMessage_Binary():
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
case WebsocketMessage_Text() when text != null:
return text(_that.field0);case WebsocketMessage_Binary() when binary != null:
return binary(_that.field0);case _:
  return null;

}
}

}

/// @nodoc


class WebsocketMessage_Text extends WebsocketMessage {
  const WebsocketMessage_Text(this.field0): super._();
  

@override final  String field0;

/// Create a copy of WebsocketMessage
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$WebsocketMessage_TextCopyWith<WebsocketMessage_Text> get copyWith => _$WebsocketMessage_TextCopyWithImpl<WebsocketMessage_Text>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is WebsocketMessage_Text&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode {
    return Object.hash(runtimeType,field0);
}

@override
String toString() {
    return 'WebsocketMessage.text(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $WebsocketMessage_TextCopyWith<$Res> implements $WebsocketMessageCopyWith<$Res> {
  factory $WebsocketMessage_TextCopyWith(WebsocketMessage_Text value, $Res Function(WebsocketMessage_Text) _then) = _$WebsocketMessage_TextCopyWithImpl;
@useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$WebsocketMessage_TextCopyWithImpl<$Res>
    implements $WebsocketMessage_TextCopyWith<$Res> {
  _$WebsocketMessage_TextCopyWithImpl(this._self, this._then);

  final WebsocketMessage_Text _self;
  final $Res Function(WebsocketMessage_Text) _then;

/// Create a copy of WebsocketMessage
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(WebsocketMessage_Text(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class WebsocketMessage_Binary extends WebsocketMessage {
  const WebsocketMessage_Binary(this.field0): super._();
  

@override final  Uint8List field0;

/// Create a copy of WebsocketMessage
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$WebsocketMessage_BinaryCopyWith<WebsocketMessage_Binary> get copyWith => _$WebsocketMessage_BinaryCopyWithImpl<WebsocketMessage_Binary>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is WebsocketMessage_Binary&&const DeepCollectionEquality().equals(other.field0, field0));
}


@override
int get hashCode {
    return Object.hash(runtimeType,const DeepCollectionEquality().hash(field0));
}

@override
String toString() {
    return 'WebsocketMessage.binary(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $WebsocketMessage_BinaryCopyWith<$Res> implements $WebsocketMessageCopyWith<$Res> {
  factory $WebsocketMessage_BinaryCopyWith(WebsocketMessage_Binary value, $Res Function(WebsocketMessage_Binary) _then) = _$WebsocketMessage_BinaryCopyWithImpl;
@useResult
$Res call({
 Uint8List field0
});




}
/// @nodoc
class _$WebsocketMessage_BinaryCopyWithImpl<$Res>
    implements $WebsocketMessage_BinaryCopyWith<$Res> {
  _$WebsocketMessage_BinaryCopyWithImpl(this._self, this._then);

  final WebsocketMessage_Binary _self;
  final $Res Function(WebsocketMessage_Binary) _then;

/// Create a copy of WebsocketMessage
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(WebsocketMessage_Binary(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as Uint8List,
  ));
}


}

// dart format on
