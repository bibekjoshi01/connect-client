//go:build android

// Package anet implements the two interface lookups used by Pion through
// Android's public bionic API, without accessing private Go runtime data.
package anet

/*
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <sys/socket.h>
static const void *ip_bytes(const struct sockaddr *addr, int family) {
    if (!addr) return 0;
    if (family == AF_INET) return &((const struct sockaddr_in *)addr)->sin_addr;
    if (family == AF_INET6) return &((const struct sockaddr_in6 *)addr)->sin6_addr;
    return 0;
}
*/
import "C"

import (
	"errors"
	"net"
	"unsafe"
)

type interfaceAddresses struct {
	iface net.Interface
	addrs []net.Addr
}

func lookup() ([]interfaceAddresses, error) {
	var head *C.struct_ifaddrs
	if C.getifaddrs(&head) != 0 {
		return nil, errors.New("Android network interfaces unavailable")
	}
	defer C.freeifaddrs(head)
	result := make([]interfaceAddresses, 0, 8)
	indices := make(map[int]int)
	for current := head; current != nil; current = current.ifa_next {
		if current.ifa_addr == nil || current.ifa_name == nil {
			continue
		}
		family := C.int(current.ifa_addr.sa_family)
		size := C.int(4)
		if family == C.AF_INET6 {
			size = 16
		} else if family != C.AF_INET {
			continue
		}
		ip := C.ip_bytes(current.ifa_addr, family)
		mask := C.ip_bytes(current.ifa_netmask, family)
		index := int(C.if_nametoindex(current.ifa_name))
		if ip == nil || mask == nil || index == 0 {
			continue
		}
		slot, ok := indices[index]
		if !ok {
			slot = len(result)
			indices[index] = slot
			flags := net.Flags(0)
			if current.ifa_flags&C.IFF_UP != 0 {
				flags |= net.FlagUp
			}
			if current.ifa_flags&C.IFF_LOOPBACK != 0 {
				flags |= net.FlagLoopback
			}
			if current.ifa_flags&C.IFF_MULTICAST != 0 {
				flags |= net.FlagMulticast
			}
			result = append(result, interfaceAddresses{
				iface: net.Interface{Index: index, Name: C.GoString(current.ifa_name), Flags: flags},
			})
		}
		result[slot].addrs = append(result[slot].addrs, &net.IPNet{
			IP:   net.IP(C.GoBytes(unsafe.Pointer(ip), size)),
			Mask: net.IPMask(C.GoBytes(unsafe.Pointer(mask), size)),
		})
	}
	return result, nil
}

func Interfaces() ([]net.Interface, error) {
	interfaces, err := lookup()
	if err != nil {
		return nil, err
	}
	result := make([]net.Interface, 0, len(interfaces))
	for _, iface := range interfaces {
		result = append(result, iface.iface)
	}
	return result, nil
}

func InterfaceAddrsByInterface(iface *net.Interface) ([]net.Addr, error) {
	if iface == nil {
		return nil, errors.New("missing network interface")
	}
	interfaces, err := lookup()
	if err != nil {
		return nil, err
	}
	for _, entry := range interfaces {
		if iface.Index == entry.iface.Index {
			return entry.addrs, nil
		}
	}
	return nil, nil
}
