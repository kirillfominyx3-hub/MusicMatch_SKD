package handlers

import (
	"context"
	"errors"
	"sync/atomic"
	"time"
)

const (
	// proxyRaceMax — максимальное число одновременных попыток в гонке прокси.
	proxyRaceMax = 3
	// proxyHedgeDelay — через сколько после старта текущих попыток запускается следующая,
	// если ни одна ещё не ответила успешно (порог «прокси молчит > 3с — переключаемся на другой»).
	proxyHedgeDelay = 3 * time.Second
	// proxyRaceAttemptTO — максимальное время одной попытки в гонке (страховка сверху).
	proxyRaceAttemptTO = 8 * time.Second
)

var errNoRaceCandidates = errors.New("нет кандидатов для гонки")

// raceCandidates реализует hedged requests: с задержкой hedgeDelay запускает попытки по
// кандидатам (не более maxConcurrent одновременно), пока одна не вернёт успех (ok=true).
// Первый успех побеждает, остальные попытки отменяются через общий ctx.
//
// Семантика результата попытки attempt:
//   - (value, true, nil)  — успех (победитель), гонка немедленно завершается;
//   - (_, false, nil)     — попытка отработала, но результата нет (гонка продолжается);
//   - (_, false, err)     — ошибка попытки (гонка продолжается, ошибка запоминается).
func raceCandidates[C any, T any](
	parent context.Context,
	candidates []C,
	hedgeDelay time.Duration,
	maxConcurrent int,
	attempt func(ctx context.Context, c C) (T, bool, error),
) (T, C, error) {
	var zeroT T
	var zeroC C
	if len(candidates) == 0 {
		return zeroT, zeroC, errNoRaceCandidates
	}
	if maxConcurrent < 1 {
		maxConcurrent = 1
	}
	if maxConcurrent > len(candidates) {
		maxConcurrent = len(candidates)
	}
	if hedgeDelay < 0 {
		hedgeDelay = 0
	}

	ctx, cancel := context.WithCancel(parent)
	defer cancel()

	type outcome struct {
		c   C
		val T
		ok  bool
		err error
	}
	// Буфер на всех кандидатов: проигравшие смогут отправить результат и не заблокируются,
	// даже если гонка уже завершилась (нет утечки горутин).
	results := make(chan outcome, len(candidates))

	launched := 0
	launch := func() {
		if launched >= len(candidates) {
			return
		}
		c := candidates[launched]
		launched++
		go func() {
			val, ok, err := attempt(ctx, c)
			results <- outcome{c: c, val: val, ok: ok, err: err}
		}()
	}

	var timer *time.Timer
	var timerC <-chan time.Time
	resetTimer := func() {
		if timer == nil {
			return
		}
		if !timer.Stop() {
			select {
			case <-timer.C:
			default:
			}
		}
		timer.Reset(hedgeDelay)
	}

	if hedgeDelay == 0 {
		// Мгновенный параллельный старт до maxConcurrent кандидатов одновременно (кто быстрее — тот победил).
		for launched < maxConcurrent && launched < len(candidates) {
			launch()
		}
	} else {
		timer = time.NewTimer(hedgeDelay)
		defer timer.Stop()
		timerC = timer.C
		launch()
	}
	finished := 0
	var lastErr error
	for finished < len(candidates) {
		select {
		case r := <-results:
			finished++
			if r.ok {
				return r.val, r.c, nil
			}
			if r.err != nil {
				lastErr = r.err
			}
			// Освободился слот — сразу запускаем следующего кандидата (быстрый failover).
			if launched < len(candidates) {
				launch()
				resetTimer()
			}
		case <-timerC:
			// Прокси молчит дольше hedgeDelay — добавляем ещё одну параллельную попытку.
			if launched < maxConcurrent && launched < len(candidates) {
				launch()
				resetTimer()
			}
		case <-ctx.Done():
			return zeroT, zeroC, parent.Err()
		}
	}
	return zeroT, zeroC, lastErr
}

// raceProxies — обёртка над raceCandidates для строковых кандидатов-прокси.
func raceProxies(
	parent context.Context,
	proxies []string,
	hedgeDelay time.Duration,
	maxConcurrent int,
	attempt func(ctx context.Context, proxy string) (string, bool, error),
) (string, string, error) {
	return raceCandidates[string, string](parent, proxies, hedgeDelay, maxConcurrent, attempt)
}

// rotateProxies циклически сдвигает список прокси относительно глобального курсора,
// чтобы гонка не всегда начиналась с одного и того же прокси.
func rotateProxies(list []string) []string {
	n := len(list)
	if n <= 1 {
		return list
	}
	start := int((atomic.AddUint64(&streamProxyCursor, 1) - 1) % uint64(n))
	out := make([]string, 0, n)
	for i := 0; i < n; i++ {
		out = append(out, list[(start+i)%n])
	}
	return out
}
