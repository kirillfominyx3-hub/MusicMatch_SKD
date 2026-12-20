package handlers

import (
	"context"
	"errors"
	"fmt"
	"runtime"
	"testing"
	"time"
)

func TestRaceCandidates_FirstSuccessWins(t *testing.T) {
	attempt := func(ctx context.Context, c string) (string, bool, error) {
		if c == "A" {
			time.Sleep(10 * time.Millisecond)
			return "url-A", true, nil
		}
		time.Sleep(200 * time.Millisecond)
		return "url-B", true, nil
	}
	val, winner, err := raceCandidates[string, string](
		context.Background(), []string{"A", "B"}, 50*time.Millisecond, 2, attempt)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if winner != "A" || val != "url-A" {
		t.Fatalf("expected winner A with url-A, got winner=%q val=%q", winner, val)
	}
}

func TestRaceCandidates_HedgeStartsSecondAfterDelay(t *testing.T) {
	startedB := make(chan time.Time, 1)
	attempt := func(ctx context.Context, c string) (string, bool, error) {
		if c == "A" {
			// Молчит дольше hedge-задержки, затем успех.
			time.Sleep(300 * time.Millisecond)
			return "url-A", true, nil
		}
		startedB <- time.Now()
		return "url-B", true, nil
	}
	hedge := 60 * time.Millisecond
	start := time.Now()
	val, winner, err := raceCandidates[string, string](
		context.Background(), []string{"A", "B"}, hedge, 2, attempt)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if winner != "B" || val != "url-B" {
		t.Fatalf("expected hedged winner B, got winner=%q val=%q", winner, val)
	}
	select {
	case bStart := <-startedB:
		if elapsed := bStart.Sub(start); elapsed < hedge/2 {
			t.Fatalf("second candidate started too early: %v", elapsed)
		}
	default:
		t.Fatal("second candidate never started")
	}
}

func TestRaceCandidates_FastFailoverBeatsHedge(t *testing.T) {
	hedge := 2 * time.Second // заведомо большой
	attempt := func(ctx context.Context, c string) (string, bool, error) {
		if c == "A" {
			return "", false, fmt.Errorf("proxy A failed fast")
		}
		return "url-B", true, nil
	}
	start := time.Now()
	val, winner, err := raceCandidates[string, string](
		context.Background(), []string{"A", "B"}, hedge, 2, attempt)
	elapsed := time.Since(start)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if winner != "B" || val != "url-B" {
		t.Fatalf("expected failover winner B, got winner=%q val=%q", winner, val)
	}
	if elapsed >= hedge {
		t.Fatalf("failover should not wait for hedge delay, took %v", elapsed)
	}
}

func TestRaceCandidates_CancelsLosers(t *testing.T) {
	loserCancelled := make(chan bool, 1)
	attempt := func(ctx context.Context, c string) (string, bool, error) {
		switch c {
		case "A":
			time.Sleep(150 * time.Millisecond)
			return "url-A", true, nil
		case "B":
			<-ctx.Done()
			loserCancelled <- true
			return "", false, ctx.Err()
		}
		return "", false, nil
	}
	val, winner, err := raceCandidates[string, string](
		context.Background(), []string{"A", "B"}, 10*time.Millisecond, 2, attempt)
	if err != nil || val != "url-A" || winner != "A" {
		t.Fatalf("expected A to win, got winner=%q val=%q err=%v", winner, val, err)
	}
	select {
	case <-loserCancelled:
	case <-time.After(2 * time.Second):
		t.Fatal("loser attempt was not canceled after winner")
	}
}

func TestRaceCandidates_AllFail(t *testing.T) {
	attempt := func(ctx context.Context, c string) (string, bool, error) {
		return "", false, fmt.Errorf("fail %s", c)
	}
	_, _, err := raceCandidates[string, string](
		context.Background(), []string{"A", "B"}, 10*time.Millisecond, 2, attempt)
	if err == nil {
		t.Fatal("expected error when all candidates fail")
	}
}

func TestRaceCandidates_NoCandidates(t *testing.T) {
	attempt := func(ctx context.Context, c string) (string, bool, error) { return "", false, nil }
	_, _, err := raceCandidates[string, string](
		context.Background(), nil, 10*time.Millisecond, 2, attempt)
	if !errors.Is(err, errNoRaceCandidates) {
		t.Fatalf("expected errNoRaceCandidates, got %v", err)
	}
}

func TestRaceCandidates_NoGoroutineLeak(t *testing.T) {
	before := runtime.NumGoroutine()
	for i := 0; i < 30; i++ {
		attempt := func(ctx context.Context, c string) (int, bool, error) {
			if c == "fast" {
				return 1, true, nil
			}
			<-ctx.Done()
			return 0, false, ctx.Err()
		}
		_, _, _ = raceCandidates[string, int](
			context.Background(), []string{"fast", "slow"}, 2*time.Millisecond, 2, attempt)
	}
	time.Sleep(150 * time.Millisecond)
	after := runtime.NumGoroutine()
	if after > before+5 {
		t.Fatalf("possible goroutine leak: before=%d after=%d", before, after)
	}
}
