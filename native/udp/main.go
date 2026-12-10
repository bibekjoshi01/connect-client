package main

/*
#include <stdint.h>
*/
import "C"

import (
	"sync"
	"unsafe"
)

var registry = struct {
	sync.Mutex
	next int64
	all  map[int64]*link
}{next: 1, all: make(map[int64]*link)}

func lookup(id C.int64_t) *link {
	registry.Lock()
	defer registry.Unlock()
	return registry.all[int64(id)]
}

//export connect_udp_create
func connect_udp_create(caller C.int, ssrc C.uint32_t, data *C.char, size C.int) C.int64_t {
	if size < 0 || size > 1024 || (size != 0 && data == nil) {
		return 0
	}
	registry.Lock()
	defer registry.Unlock()
	if len(registry.all) >= 2 || registry.next == 1<<63-1 {
		return 0
	}
	l, err := newLink(caller != 0, uint32(ssrc), C.GoStringN(data, size), false, false)
	if err != nil {
		return 0
	}
	id := registry.next
	registry.next++
	registry.all[id] = l
	return C.int64_t(id)
}

//export connect_udp_description
func connect_udp_description(id C.int64_t, out *C.char, capacity C.int) C.int {
	l := lookup(id)
	if l == nil || out == nil || capacity != maxDescription {
		return 0
	}
	data, err := l.localDescription()
	if err != nil || len(data) > int(capacity) {
		return 0
	}
	copy(unsafe.Slice((*byte)(unsafe.Pointer(out)), int(capacity)), data)
	return C.int(len(data))
}

//export connect_udp_connect
func connect_udp_connect(id C.int64_t, data *C.char, size C.int) C.int {
	l := lookup(id)
	if l == nil || data == nil || size <= 0 || size > maxDescription ||
		l.connect(C.GoBytes(unsafe.Pointer(data), size)) != nil {
		return 0
	}
	return 1
}

//export connect_udp_write
func connect_udp_write(id C.int64_t, data *C.char, size C.int) C.int {
	l := lookup(id)
	if l == nil || data == nil || size < 52 || size > 112 || !l.write(C.GoBytes(unsafe.Pointer(data), size)) {
		return 0
	}
	return 1
}

//export connect_udp_read
func connect_udp_read(id C.int64_t, out *C.char, capacity C.int) C.int {
	l := lookup(id)
	if l == nil || out == nil || capacity != 112 {
		return 0
	}
	packet := l.read()
	copy(unsafe.Slice((*byte)(unsafe.Pointer(out)), int(capacity)), packet)
	return C.int(len(packet))
}

//export connect_udp_rtt
func connect_udp_rtt(id C.int64_t) C.int {
	if l := lookup(id); l != nil {
		return C.int(l.reportRTT.Load())
	}
	return -1
}

//export connect_udp_relay
func connect_udp_relay(id C.int64_t) C.int {
	if l := lookup(id); l != nil && l.relay.Load() {
		return 1
	}
	return 0
}

//export connect_udp_close
func connect_udp_close(id C.int64_t) {
	registry.Lock()
	l := registry.all[int64(id)]
	delete(registry.all, int64(id))
	registry.Unlock()
	if l != nil {
		l.close()
	}
}

func main() {}
