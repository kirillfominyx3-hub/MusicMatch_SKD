package handlers

import (
	"testing"
)

func TestMergeHarvestedProxiesKeepsAliveAndDropsDead(t *testing.T) {
	origProxies := getHarvestedYouTubeProxies()
	defer setHarvestedProxies(origProxies)

	pOldAlive := "http://198.51.100.11:8080"
	pOldDead := "http://198.51.100.12:8080"
	pFresh := "http://198.51.100.13:8080"

	setHarvestedProxies([]string{pOldAlive, pOldDead})

	proxyHealthMu.Lock()
	proxyHealthMap[pOldDead] = &proxyHealthState{dead: true}
	delete(proxyHealthMap, pOldAlive)
	delete(proxyHealthMap, pFresh)
	proxyHealthMu.Unlock()
	defer func() {
		proxyHealthMu.Lock()
		delete(proxyHealthMap, pOldDead)
		proxyHealthMu.Unlock()
	}()

	total := mergeHarvestedProxies([]string{pFresh})
	if total != 2 {
		t.Fatalf("expected 2 proxies after merge (fresh + old alive), got %d: %v", total, getHarvestedYouTubeProxies())
	}
	got := getHarvestedYouTubeProxies()
	if got[0] != pFresh || got[1] != pOldAlive {
		t.Fatalf("expected [%s, %s], got %v", pFresh, pOldAlive, got)
	}
}
