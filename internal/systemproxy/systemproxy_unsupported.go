//go:build !darwin

package systemproxy

func enable(Mode, string, int) error             { return ErrNotSupported }
func enableLocalHTTP(string, int) error            { return ErrNotSupported }
func disableMatching(string, int) (bool, error)    { return false, ErrNotSupported }
func disable() error                               { return ErrNotSupported }
func get() (Status, error)                         { return Status{}, ErrNotSupported }
func effective() (EffectiveStatus, error)          { return EffectiveStatus{}, ErrNotSupported }
