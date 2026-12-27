#pragma once
/// To Kotlin. `kind` is "ask" (id is the request, body is JSON) or "changed" (body is JSON). From any thread.
void bridge_send(const char * _Nonnull kind, int id, const char * _Nonnull body);
