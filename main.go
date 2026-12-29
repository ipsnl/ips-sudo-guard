// sudoguard manages sudo access and time-limited passwordless sudo.
package main

import (
	"flag"
	"fmt"
	"os"
	"os/exec"
	"runtime"
	"slices"
	"strings"
	"syscall"
	"time"
)

const stampFormat = "20060102150405Z" // sudoers NOTAFTER, always UTC

const usage = `Usage:
  sudog allow <user> [-d hours]   passwordless sudo, default 1 hour, max 8760
  sudog decline <user>            require a password again
  sudog status <user>             show whether it is on and the time left
  sudog add <user>                give full sudo, with password
  sudog remove <user>             take sudo away, including any passwordless access

Runs sudo itself when needed.`

func main() {
	if err := run(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, "sudog:", err)
		os.Exit(1)
	}
}

func run(args []string) error {
	if len(args) < 2 {
		return fmt.Errorf("missing arguments\n%s", usage)
	}
	cmd, name := args[0], args[1]
	fs := flag.NewFlagSet(cmd, flag.ExitOnError)
	fs.Usage = func() { fmt.Fprintln(os.Stderr, usage) }
	hours := 1
	switch cmd {
	case "allow":
		fs.IntVar(&hours, "d", 1, "duration in hours")
	case "decline", "status", "add", "remove":
	default:
		return fmt.Errorf("unknown command %q\n%s", cmd, usage)
	}
	fs.Parse(args[2:])
	if fs.NArg() > 0 {
		return fmt.Errorf("unexpected argument %q\n%s", fs.Arg(0), usage)
	}
	if hours < 1 || hours > 8760 {
		return fmt.Errorf("-d must be between 1 and 8760 hours")
	}
	if os.Geteuid() != 0 {
		self, err := os.Executable()
		if err != nil {
			return err
		}
		if !hasSudo() {
			fmt.Fprintln(os.Stderr, "sudo is not installed; using su, which asks for the root password")
			return syscall.Exec("/bin/su", append([]string{"su", "-c", `exec "$0" "$@"`, "--", "root", self}, args...), os.Environ())
		}
		// Replaces this process, so sudo owns the terminal for its password prompt.
		return syscall.Exec("/usr/bin/sudo", append([]string{"sudo", "-u", "root", "--", self}, args...), os.Environ())
	}

	// id(1) also finds LDAP/SSSD users, which os/user misses in a static Linux binary.
	out, err := exec.Command("/usr/bin/id", "-u", "--", name).Output()
	if err != nil {
		return fmt.Errorf("unknown user %q", name)
	}
	uid := strings.TrimSpace(string(out))
	// The uid keeps dots out of the filename (sudo skips such files); "zz-" sorts last, and the last match wins.
	path := "/etc/sudoers.d/zz-sudoguard-" + uid

	if cmd == "decline" {
		if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
			return err
		}
		// sudo remembers a typed password for minutes; without this, decline seems to do nothing.
		if hasSudo() {
			if out, err := exec.Command("/usr/bin/sudo", "-n", "-u", name, "--", "/usr/bin/sudo", "-K").CombinedOutput(); err != nil {
				return fmt.Errorf("passwordless sudo is off for %s, but clearing the remembered password failed: %w\n%s", name, err, out)
			}
		}
		fmt.Printf("sudoguard's passwordless sudo is off for %s\n", name)
		return nil
	}

	if cmd == "status" {
		return status(path, name)
	}
	if cmd == "remove" {
		return remove(path, name)
	}

	if !hasSudo() {
		if err := installSudo(); err != nil {
			return err
		}
	}
	if cmd == "add" {
		return add(name)
	}
	// The rule grants ALL, so only give it to someone who can already get a root shell.
	if !hasFullSudo(name) {
		return fmt.Errorf("%s does not have full sudo access. To give it: sudog add %s", name, name)
	}
	until := time.Now().Add(time.Duration(hours) * time.Hour)
	if err := install(path, fmt.Sprintf("# sudoguard: %q\n#%s ALL=(ALL:ALL) NOTAFTER=%s NOPASSWD: ALL\n",
		name, uid, until.UTC().Format(stampFormat))); err != nil {
		return err
	}
	fmt.Printf("%s has passwordless sudo until %s\n", name, until.Format("2006-01-02 15:04:05 MST"))
	return nil
}

func status(path, name string) error {
	rule, err := os.ReadFile(path)
	if os.IsNotExist(err) {
		fmt.Printf("sudoguard's passwordless sudo is off for %s\n", name)
		return nil
	}
	if err != nil {
		return err
	}
	_, rest, _ := strings.Cut(string(rule), "NOTAFTER=")
	stamp, _, _ := strings.Cut(rest, " ")
	until, err := time.Parse(stampFormat, stamp)
	if err != nil {
		return fmt.Errorf("cannot read the expiry in %s: %w", path, err)
	}
	when := until.Local().Format("2006-01-02 15:04:05 MST")
	if left := time.Until(until); left > 0 {
		fmt.Printf("sudoguard's passwordless sudo is on for %s until %s (%s left)\n", name, when, left.Round(time.Second))
	} else {
		fmt.Printf("sudoguard's passwordless sudo is off for %s (expired %s)\n", name, when)
	}
	return nil
}

func hasFullSudo(name string) bool {
	return exec.Command("/usr/bin/sudo", "-n", "-l", "-U", name, "/bin/sh").Run() == nil
}

// adminGroup returns the group that the system's default sudoers gives full sudo, and its members.
func adminGroup() (group string, members []string, err error) {
	if runtime.GOOS == "darwin" {
		out, err := exec.Command("/usr/bin/dscl", ".", "-read", "/Groups/admin", "GroupMembership").Output()
		return "admin", strings.Fields(strings.TrimPrefix(string(out), "GroupMembership:")), err
	}
	for _, group := range []string{"sudo", "wheel"} {
		if out, err := exec.Command("/usr/bin/getent", "group", group).Output(); err == nil {
			line := strings.TrimSpace(string(out))
			return group, strings.Split(line[strings.LastIndex(line, ":")+1:], ","), nil
		}
	}
	return "", nil, fmt.Errorf("no sudo or wheel group on this system")
}

// editGroup adds (-a) or deletes (-d) a member.
func editGroup(op, name, group string) error {
	cmd := exec.Command("/usr/bin/gpasswd", op, name, group)
	if runtime.GOOS == "darwin" {
		cmd = exec.Command("/usr/sbin/dseditgroup", "-o", "edit", op, name, "-t", "user", group)
	}
	if out, err := cmd.CombinedOutput(); err != nil {
		return fmt.Errorf("changing group %s failed: %w\n%s", group, err, out)
	}
	return nil
}

func add(name string) error {
	group, _, err := adminGroup()
	if err != nil {
		return err
	}
	if err := editGroup("-a", name, group); err != nil {
		return err
	}
	if !hasFullSudo(name) {
		return fmt.Errorf("%s is now in group %s, but sudoers does not give that group full sudo", name, group)
	}
	fmt.Printf("%s has sudo (group %s); sessions already open need a new login\n", name, group)
	return nil
}

func remove(path, name string) error {
	group, members, err := adminGroup()
	if err != nil {
		return err
	}
	isMember := slices.Contains(members, name)
	if isMember && !slices.ContainsFunc(members, func(m string) bool { return m != name && m != "root" }) {
		return fmt.Errorf("%s is the last member of group %s; add someone else first, or you could lock yourself out", name, group)
	}
	if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
		return err
	}
	if isMember {
		if err := editGroup("-d", name, group); err != nil {
			return err
		}
	}
	if hasFullSudo(name) {
		return fmt.Errorf("%s still has sudo through another sudoers rule; see: sudo -l -U %s", name, name)
	}
	fmt.Printf("%s has no full sudo access; sessions already open keep it until logout\n", name)
	return nil
}

func hasSudo() bool {
	_, err := os.Stat("/usr/bin/sudo")
	return err == nil
}

func installSudo() error {
	script := "dnf install -y sudo"
	if _, err := exec.LookPath("apt-get"); err == nil {
		script = "apt-get update && apt-get install -y sudo"
	}
	fmt.Printf("sudo is not installed. Run %q now? [y/N] ", script)
	var answer string
	fmt.Scanln(&answer)
	if !strings.EqualFold(answer, "y") && !strings.EqualFold(answer, "yes") {
		return fmt.Errorf("sudo is not installed; nothing was changed")
	}
	cmd := exec.Command("/bin/sh", "-c", script)
	cmd.Stdin, cmd.Stdout, cmd.Stderr = os.Stdin, os.Stdout, os.Stderr
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("installing sudo failed: %w", err)
	}
	return nil
}

// install validates the rule before moving it into place, so sudo never sees a broken file.
func install(path, rule string) error {
	// sudo ignores files with a dot in the name, so the temp file is never active.
	f, err := os.CreateTemp("/etc/sudoers.d", "sudoguard.*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	defer f.Close()
	if _, err := f.WriteString(rule); err != nil {
		return err
	}
	if err := f.Chmod(0o440); err != nil {
		return err
	}
	if out, err := exec.Command("/usr/sbin/visudo", "-cf", f.Name()).CombinedOutput(); err != nil {
		if strings.Contains(string(out), "sudo-rs") {
			return fmt.Errorf("this system uses sudo-rs, which does not support NOTAFTER; nothing was changed.\n" +
				"Switch to the original sudo first: sudo update-alternatives --set sudo /usr/bin/sudo.ws")
		}
		return fmt.Errorf("visudo rejected the rule: %w\n%s", err, out)
	}
	return os.Rename(f.Name(), path)
}
