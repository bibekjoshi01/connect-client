// Package main builds the Android transport library. Pion supplies ICE,
// DTLS and SRTP; call identity and signaling are established by endpoint TLS.
package main

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"encoding/binary"
	"encoding/json"
	"errors"
	"io"
	"math/big"
	"net"
	"sync"
	"sync/atomic"
	"time"

	"github.com/pion/dtls/v3"
	"github.com/pion/ice/v4"
	"github.com/pion/logging"
	"github.com/pion/rtcp"
	"github.com/pion/srtp/v3"
	"github.com/pion/stun/v4"
	"github.com/pion/transport/v5/packetio"
)

const (
	peerName       = "connect-peer.invalid"
	maxDescription = 4096
	maxDatagram    = 1200
	maxCandidates  = 16
	probeInterval  = time.Second
	probeFreshness = 3 * probeInterval
)

var errLink = errors.New("UDP media unavailable")

type iceServers struct {
	STUN       string `json:"stun"`
	TURN       string `json:"turn"`
	Username   string `json:"username"`
	Credential string `json:"credential"`
}

type description struct {
	SSRC        uint32   `json:"ssrc"`
	Ufrag       string   `json:"ufrag"`
	Password    string   `json:"password"`
	Certificate []byte   `json:"certificate"`
	Candidates  []string `json:"candidates"`
}

type link struct {
	ctx       context.Context
	cancel    context.CancelFunc
	agent     *ice.Agent
	cert      tls.Certificate
	caller    bool
	ssrc      uint32
	logger    *logging.DefaultLoggerFactory
	gathered  chan struct{}
	datagrams chan []byte
	audio     chan []byte
	handshake *packetio.Buffer
	secure    atomic.Pointer[protection]
	connected atomic.Bool
	closeOnce sync.Once
	relay     atomic.Bool
}

type protection struct {
	remoteSSRC uint32
	conn       *ice.Conn
	dtls       *dtls.Conn
	send       *srtp.Context
	receive    *srtp.Context
	sendMu     sync.Mutex
	probeMu    sync.Mutex
	probeID    uint32
	probeSent  time.Time
	probeReply time.Time
	probeRTT   int
}

func newLink(caller bool, ssrc uint32, rawServers string, loopback, relayOnly bool) (*link, error) {
	if len(rawServers) > 1024 || ssrc == 0 {
		return nil, errLink
	}
	var settings iceServers
	if rawServers != "" && json.Unmarshal([]byte(rawServers), &settings) != nil {
		return nil, errLink
	}
	var urls []*stun.URI
	for _, raw := range []string{settings.STUN, settings.TURN} {
		if raw == "" {
			continue
		}
		u, err := stun.ParseURI(raw)
		if err != nil || u.Proto != stun.ProtoTypeUDP ||
			(u.Scheme != stun.SchemeTypeSTUN && u.Scheme != stun.SchemeTypeTURN) {
			return nil, errLink
		}
		if u.Scheme == stun.SchemeTypeTURN {
			if settings.Username == "" || settings.Credential == "" {
				return nil, errLink
			}
			u.Username, u.Password = settings.Username, settings.Credential
		}
		urls = append(urls, u)
	}
	logger := &logging.DefaultLoggerFactory{DefaultLogLevel: logging.LogLevelDisabled, Writer: io.Discard}
	ipFilter := func(ip net.IP) bool {
		return ip != nil && (ip.IsGlobalUnicast() || (loopback && ip.IsLoopback()))
	}
	opts := []ice.AgentOption{
		ice.WithUrls(urls),
		ice.WithNetworkTypes([]ice.NetworkType{ice.NetworkTypeUDP4, ice.NetworkTypeUDP6}),
		ice.WithTURNTransportProtocols([]ice.NetworkType{ice.NetworkTypeUDP4, ice.NetworkTypeUDP6}),
		ice.WithMulticastDNSMode(ice.MulticastDNSModeDisabled),
		ice.WithIPFilter(ipFilter),
		ice.WithRemoteIPFilter(ipFilter),
		ice.WithLoggerFactory(logger),
	}
	if loopback {
		opts = append(opts, ice.WithIncludeLoopback())
	}
	if relayOnly {
		opts = append(opts, ice.WithCandidateTypes([]ice.CandidateType{ice.CandidateTypeRelay}))
	}
	agent, err := ice.NewAgentWithOptions(opts...)
	if err != nil {
		return nil, errLink
	}
	cert, err := newCertificate()
	if err != nil {
		_ = agent.Close()
		return nil, errLink
	}
	ctx, cancel := context.WithCancel(context.Background())
	l := &link{
		ctx: ctx, cancel: cancel, agent: agent, cert: cert, caller: caller, ssrc: ssrc, logger: logger,
		gathered: make(chan struct{}), datagrams: make(chan []byte, 32), audio: make(chan []byte, 16),
		handshake: packetio.NewBuffer(),
	}
	l.handshake.SetLimitCount(16)
	var done sync.Once
	if agent.OnCandidate(func(c ice.Candidate) {
		if c == nil {
			done.Do(func() { close(l.gathered) })
		}
	}) != nil || agent.GatherCandidates() != nil {
		l.close()
		return nil, errLink
	}
	return l, nil
}

func newCertificate() (tls.Certificate, error) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return tls.Certificate{}, err
	}
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
	if err != nil {
		return tls.Certificate{}, err
	}
	now := time.Now()
	cert := &x509.Certificate{
		SerialNumber: serial, DNSNames: []string{peerName}, NotBefore: now.Add(-30 * time.Minute),
		NotAfter: now.Add(8 * time.Hour), BasicConstraintsValid: true, IsCA: true,
		KeyUsage:    x509.KeyUsageDigitalSignature | x509.KeyUsageCertSign,
		ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageClientAuth, x509.ExtKeyUsageServerAuth},
	}
	der, err := x509.CreateCertificate(rand.Reader, cert, cert, &key.PublicKey, key)
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}, err
}

func (l *link) localDescription() ([]byte, error) {
	select {
	case <-l.gathered:
	case <-time.After(1800 * time.Millisecond):
		// Host candidates are usable even if a STUN or TURN server is slow.
	case <-l.ctx.Done():
		return nil, errLink
	}
	ufrag, password, err := l.agent.GetLocalUserCredentials()
	if err != nil {
		return nil, errLink
	}
	candidates, err := l.agent.GetLocalCandidates()
	if err != nil || len(candidates) == 0 {
		return nil, errLink
	}
	d := description{SSRC: l.ssrc, Ufrag: ufrag, Password: password, Certificate: l.cert.Certificate[0]}
	// Keep usable relay and reflexive alternatives if the phone has many interfaces.
	for _, kind := range []ice.CandidateType{ice.CandidateTypeRelay, ice.CandidateTypeServerReflexive, ice.CandidateTypeHost} {
		for _, c := range candidates {
			if c.Type() == kind && len(d.Candidates) < maxCandidates {
				d.Candidates = append(d.Candidates, c.Marshal())
			}
		}
	}
	out, err := json.Marshal(d)
	if len(out) > maxDescription {
		return nil, errLink
	}
	return out, err
}

func (l *link) connect(raw []byte) error {
	if len(raw) == 0 || len(raw) > maxDescription || !l.connected.CompareAndSwap(false, true) {
		return errLink
	}
	ctx, cancel := context.WithTimeout(l.ctx, 6*time.Second)
	defer cancel()
	var peer description
	if json.Unmarshal(raw, &peer) != nil || peer.SSRC == 0 || len(peer.Ufrag) < 4 || len(peer.Ufrag) > 64 ||
		len(peer.Password) < 22 || len(peer.Password) > 128 || len(peer.Candidates) == 0 ||
		len(peer.Candidates) > maxCandidates || len(peer.Certificate) > 768 {
		return errLink
	}
	cert, err := x509.ParseCertificate(peer.Certificate)
	if err != nil || cert.VerifyHostname(peerName) != nil {
		return errLink
	}
	for _, entry := range peer.Candidates {
		c, err := ice.UnmarshalCandidate(entry)
		if err != nil || c.Component() != 1 || net.ParseIP(c.Address()) == nil ||
			(c.NetworkType() != ice.NetworkTypeUDP4 && c.NetworkType() != ice.NetworkTypeUDP6) {
			return errLink
		}
		if err := l.agent.AddRemoteCandidate(c); err != nil {
			return errLink
		}
	}
	var conn *ice.Conn
	if l.caller {
		conn, err = l.agent.Dial(ctx, peer.Ufrag, peer.Password)
	} else {
		conn, err = l.agent.Accept(ctx, peer.Ufrag, peer.Password)
	}
	if err != nil {
		return errLink
	}
	go l.demultiplex(conn)
	pool := x509.NewCertPool()
	pool.AddCert(cert)
	options := []dtls.Option{
		dtls.WithCertificates(l.cert),
		dtls.WithCipherSuites(dtls.TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256),
		dtls.WithExtendedMasterSecret(dtls.RequireExtendedMasterSecret),
		dtls.WithSRTPProtectionProfiles(dtls.SRTP_AEAD_AES_128_GCM),
		dtls.WithFlightInterval(200 * time.Millisecond),
		dtls.WithMTU(maxDatagram),
		dtls.WithLoggerFactory(l.logger),
		dtls.WithVerifyPeerCertificate(func(certs [][]byte, _ [][]*x509.Certificate) error {
			if len(certs) != 1 || subtle.ConstantTimeCompare(certs[0], peer.Certificate) != 1 {
				return errLink
			}
			return nil
		}),
	}
	packet := &dtlsPackets{Conn: conn, input: l.handshake}
	var secure *dtls.Conn
	if l.caller {
		opts := []dtls.ClientOption{dtls.WithRootCAs(pool), dtls.WithServerName(peerName)}
		for _, option := range options {
			opts = append(opts, option)
		}
		secure, err = dtls.ClientWithOptions(packet, conn.RemoteAddr(), opts...)
	} else {
		opts := []dtls.ServerOption{dtls.WithClientAuth(dtls.RequireAndVerifyClientCert), dtls.WithClientCAs(pool)}
		for _, option := range options {
			opts = append(opts, option)
		}
		secure, err = dtls.ServerWithOptions(packet, conn.RemoteAddr(), opts...)
	}
	if err != nil || secure.HandshakeContext(ctx) != nil {
		return errLink
	}
	state, ok := secure.ConnectionState()
	profile, negotiated := secure.SelectedSRTPProtectionProfile()
	if !ok || !negotiated || profile != dtls.SRTP_AEAD_AES_128_GCM {
		_ = secure.Close()
		return errLink
	}
	cfg := srtp.Config{Profile: srtp.ProtectionProfileAeadAes128Gcm}
	if cfg.ExtractSessionKeysFromDTLS(&state, l.caller) != nil {
		_ = secure.Close()
		return errLink
	}
	send, err := srtp.CreateContext(cfg.Keys.LocalMasterKey, cfg.Keys.LocalMasterSalt, cfg.Profile)
	if err != nil {
		_ = secure.Close()
		return errLink
	}
	receive, err := srtp.CreateContext(cfg.Keys.RemoteMasterKey, cfg.Keys.RemoteMasterSalt, cfg.Profile,
		srtp.SRTPReplayProtection(64), srtp.SRTCPReplayProtection(64))
	if err != nil {
		_ = secure.Close()
		return errLink
	}
	if l.ctx.Err() != nil {
		_ = secure.Close()
		return errLink
	}
	pair, _ := l.agent.GetSelectedCandidatePair()
	if pair != nil {
		l.relay.Store(pair.Local.Type() == ice.CandidateTypeRelay || pair.Remote.Type() == ice.CandidateTypeRelay)
	}
	p := &protection{remoteSSRC: peer.SSRC, conn: conn, dtls: secure, send: send, receive: receive}
	l.secure.Store(p)
	if l.ctx.Err() != nil {
		_ = secure.Close()
		return errLink
	}
	go l.readProtected(p)
	go l.probe(p)
	return nil
}

// RFC 7983 multiplexes DTLS and RTP/RTCP on the nominated ICE pair.
func (l *link) demultiplex(conn *ice.Conn) {
	var buffer [maxDatagram + 1]byte
	for {
		n, err := conn.Read(buffer[:])
		if err != nil {
			l.cancel()
			_ = l.handshake.Close()
			return
		}
		if n == 0 || n > maxDatagram {
			continue
		}
		switch first := buffer[0]; {
		case first >= 20 && first <= 63:
			_, _ = l.handshake.Write(buffer[:n], nil)
		case first >= 128 && first <= 191:
			if len(l.datagrams) == cap(l.datagrams) {
				continue
			}
			select {
			case l.datagrams <- bytes.Clone(buffer[:n]):
			default:
			}
		}
	}
}

type dtlsPackets struct {
	*ice.Conn
	input *packetio.Buffer
}

func (d *dtlsPackets) ReadFrom(buf []byte) (int, net.Addr, error) {
	n, _, err := d.input.Read(buf, nil)
	return n, d.RemoteAddr(), err
}

func (d *dtlsPackets) WriteTo(buf []byte, _ net.Addr) (int, error) {
	return d.Conn.Write(buf)
}

func (d *dtlsPackets) SetReadDeadline(t time.Time) error { return d.input.SetReadDeadline(t) }

func (d *dtlsPackets) SetDeadline(t time.Time) error {
	if err := d.SetReadDeadline(t); err != nil {
		return err
	}
	return d.SetWriteDeadline(t)
}

func (d *dtlsPackets) Close() error { return d.input.Close() }

func (l *link) readProtected(p *protection) {
	for {
		select {
		case <-l.ctx.Done():
			return
		case packet := <-l.datagrams:
			if len(packet) < 12 {
				continue
			}
			if packet[1] >= 192 && packet[1] <= 223 {
				if binary.BigEndian.Uint32(packet[4:8]) != p.remoteSSRC {
					continue
				}
				raw, err := p.receive.DecryptRTCP(nil, packet, nil)
				if err == nil {
					l.receiveProbe(p, raw)
				}
				continue
			}
			if packet[0] != 0x80 || packet[1] != 111 || binary.BigEndian.Uint32(packet[8:12]) != p.remoteSSRC {
				continue
			}
			raw, err := p.receive.DecryptRTP(nil, packet, nil)
			if err == nil && len(raw) <= 112 {
				select {
				case l.audio <- raw:
				default: // UDP packets are independent. Drop a packet instead of queuing stale audio.
				}
			}
		}
	}
}

const probeName = "CNRT"

func (p *protection) sendPacket(packet []byte, control bool) bool {
	p.sendMu.Lock()
	defer p.sendMu.Unlock()
	var err error
	if control {
		packet, err = p.send.EncryptRTCP(nil, packet, nil)
	} else {
		packet, err = p.send.EncryptRTP(nil, packet, nil)
	}
	if err != nil {
		return false
	}
	_ = p.conn.SetWriteDeadline(time.Now().Add(20 * time.Millisecond))
	_, err = p.conn.Write(packet)
	return err == nil
}

func (l *link) write(packet []byte) bool {
	p := l.secure.Load()
	return p != nil && l.ctx.Err() == nil && len(packet) >= 52 && len(packet) <= 112 &&
		binary.BigEndian.Uint32(packet[8:12]) == l.ssrc && p.sendPacket(packet, false)
}

func (l *link) read() []byte {
	select {
	case <-l.ctx.Done():
		return nil
	case data := <-l.audio:
		return data
	}
}

func (l *link) probe(p *protection) {
	tick := time.NewTicker(probeInterval)
	defer tick.Stop()
	for {
		select {
		case <-l.ctx.Done():
			return
		case <-tick.C:
			p.probeMu.Lock()
			p.probeID++
			id := p.probeID
			p.probeSent = time.Now()
			p.probeMu.Unlock()
			l.sendProbe(p, 0, id)
		}
	}
}

func (l *link) sendProbe(p *protection, subtype uint8, id uint32) {
	data := binary.BigEndian.AppendUint32(nil, id)
	packet, err := (&rtcp.ApplicationDefined{SubType: subtype, SSRC: l.ssrc, Name: probeName, Data: data}).Marshal()
	if err == nil {
		p.sendPacket(packet, true)
	}
}

func (l *link) receiveProbe(p *protection, raw []byte) {
	var app rtcp.ApplicationDefined
	if (&app).Unmarshal(raw) != nil || app.Name != probeName || len(app.Data) != 4 {
		return
	}
	id := binary.BigEndian.Uint32(app.Data)
	switch app.SubType {
	case 0:
		l.sendProbe(p, 1, id)
	case 1:
		p.probeMu.Lock()
		if id == p.probeID && !p.probeSent.IsZero() {
			p.probeReply = time.Now()
			p.probeRTT = int(p.probeReply.Sub(p.probeSent).Milliseconds())
			p.probeSent = time.Time{}
		}
		p.probeMu.Unlock()
	}
}

func (l *link) rtt() int {
	p := l.secure.Load()
	if p == nil || l.ctx.Err() != nil {
		return -1
	}
	p.probeMu.Lock()
	defer p.probeMu.Unlock()
	if p.probeReply.IsZero() || time.Since(p.probeReply) >= probeFreshness {
		return -1
	}
	return p.probeRTT
}

func (l *link) close() {
	l.closeOnce.Do(func() {
		l.cancel()
		_ = l.handshake.Close()
		if p := l.secure.Load(); p != nil {
			_ = p.dtls.Close()
		}
		_ = l.agent.Close()
	})
}
