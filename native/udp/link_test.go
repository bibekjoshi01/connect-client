package main

import (
	"bytes"
	"context"
	"encoding/binary"
	"encoding/json"
	"net"
	"strings"
	"testing"
	"time"

	"github.com/pion/ice/v4"
	"github.com/pion/rtcp"
	"github.com/pion/turn/v5"
)

func TestRoundTripSampleExpiresAndRefreshes(t *testing.T) {
	l := &link{ctx: context.Background()}
	p := &protection{probeReply: time.Now().Add(-probeFreshness), probeRTT: 20}
	l.secure.Store(p)
	if l.rtt() != -1 {
		t.Fatal("stale probe still marked UDP ready")
	}

	p.probeID = 12
	p.probeSent = time.Now()
	for _, id := range []uint32{11, 12} {
		packet, err := (&rtcp.ApplicationDefined{
			SubType: 1, Name: probeName, Data: binary.BigEndian.AppendUint32(nil, id),
		}).Marshal()
		if err != nil {
			t.Fatal(err)
		}
		l.receiveProbe(p, packet)
		if (l.rtt() >= 0) != (id == p.probeID) {
			t.Fatalf("unexpected UDP readiness after probe %d", id)
		}
	}
}

func TestICEVerifiedDTLSSRTPOpensBothDirections(t *testing.T) {
	a, err := newLink(true, 101, "", true, false)
	if err != nil {
		t.Fatal(err)
	}
	defer a.close()
	b, err := newLink(false, 102, "", true, false)
	if err != nil {
		t.Fatal(err)
	}
	defer b.close()
	offer, err := a.localDescription()
	if err != nil {
		t.Fatal(err)
	}
	answer, err := b.localDescription()
	if err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 2)
	go func() { done <- a.connect(answer) }()
	go func() { done <- b.connect(offer) }()
	for range 2 {
		if err := <-done; err != nil {
			t.Fatal(err)
		}
	}
	for _, pair := range [][2]*link{{a, b}, {b, a}} {
		packet := make([]byte, 52)
		packet[0], packet[1] = 0x80, 111
		binary.BigEndian.PutUint32(packet[8:12], pair[0].ssrc)
		copy(packet[12:], []byte("fixture"))
		if !pair[0].write(packet) {
			t.Fatal("SRTP write failed")
		}
		select {
		case received := <-pair[1].audio:
			if !bytes.Equal(received, packet) {
				t.Fatal("SRTP payload mismatch")
			}
		case <-time.After(2 * time.Second):
			t.Fatal("SRTP did not arrive")
		}
	}
	until := time.Now().Add(3 * time.Second)
	for a.rtt() < 0 && time.Now().Before(until) {
		time.Sleep(20 * time.Millisecond)
	}
	if a.rtt() < 0 {
		t.Fatal("missing authenticated SRTCP round-trip sample")
	}
}

func TestTURNRelaysVerifiedMedia(t *testing.T) {
	socket, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	const realm, username, credential = "connect.test", "fixture", "turn-test-password"
	server, err := turn.NewServer(turn.ServerConfig{
		Realm: realm,
		AuthHandler: func(r *turn.RequestAttributes) (string, []byte, bool) {
			return username, turn.GenerateAuthKey(username, realm, credential), r.Username == username
		},
		PacketConnConfigs: []turn.PacketConnConfig{{
			PacketConn: socket,
			RelayAddressGenerator: &turn.RelayAddressGeneratorStatic{
				RelayAddress: net.IPv4(127, 0, 0, 1), Address: "127.0.0.1",
			},
		}},
	})
	if err != nil {
		_ = socket.Close()
		t.Fatal(err)
	}
	defer server.Close()
	servers, _ := json.Marshal(iceServers{
		TURN:     "turn:" + socket.LocalAddr().String() + "?transport=udp",
		Username: username, Credential: credential,
	})
	a, err := newLink(true, 201, string(servers), true, true)
	if err != nil {
		t.Fatal(err)
	}
	defer a.close()
	b, err := newLink(false, 202, string(servers), true, true)
	if err != nil {
		t.Fatal(err)
	}
	defer b.close()
	relayOnly := func(l *link) []byte {
		local, err := l.localDescription()
		if err != nil {
			t.Fatal(err)
		}
		var d description
		if err := json.Unmarshal(local, &d); err != nil {
			t.Fatal(err)
		}
		var relay []string
		for _, raw := range d.Candidates {
			c, err := ice.UnmarshalCandidate(raw)
			if err == nil && c.Type() == ice.CandidateTypeRelay && strings.Contains(raw, "127.0.0.1") {
				relay = append(relay, raw)
			}
		}
		if len(relay) == 0 {
			t.Fatal("no authenticated TURN allocation")
		}
		d.Candidates = relay
		raw, _ := json.Marshal(d)
		return raw
	}
	offer, answer := relayOnly(a), relayOnly(b)
	done := make(chan error, 2)
	go func() { done <- a.connect(answer) }()
	go func() { done <- b.connect(offer) }()
	for range 2 {
		if err := <-done; err != nil {
			t.Fatal(err)
		}
	}
	if !a.relay.Load() || !b.relay.Load() {
		t.Fatal("ICE did not select a TURN path")
	}
	packet := make([]byte, 52)
	packet[0], packet[1] = 0x80, 111
	binary.BigEndian.PutUint32(packet[8:12], a.ssrc)
	if !a.write(packet) {
		t.Fatal("TURN SRTP write failed")
	}
	select {
	case received := <-b.audio:
		if !bytes.Equal(packet, received) {
			t.Fatal("TURN SRTP payload mismatch")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("no TURN media")
	}
}
