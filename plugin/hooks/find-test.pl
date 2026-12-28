#!/usr/bin/env perl
# Reads a shell command from stdin. If it runs tests or changes a DB through artisan, prints what was found and exits 1; otherwise exits 0.
# Parses shell syntax instead of searching text, so a commit message or a grep that mentions "phpunit" does not count.
use strict;
use warnings;

my %RUNNER = map { $_ => 1 } qw(phpunit pest paratest codecept behat phpspec pytest py.test tox nox jest vitest mocha ava
    cypress playwright rspec gotestsum ctest);
my %SHELL = map { $_ => 1 } qw(bash sh zsh dash ash ksh);
my $TEST_NAME = qr/^(?:[\w-]+:)?(?:tests?|e2e|unit|phpunit|pest)(?:[:_.-].*)?$/;

local $/;
my $input = <STDIN>;
my $found = scan(defined $input ? $input : '', 0);
if (defined $found) { print $found; exit 1 }
exit 0;

# Split into simple commands and return the first runner found.
sub scan {
    my ($s, $depth) = @_;
    return undef if $depth > 8;
    my (@commands, @words, @inner, @heredocs);
    my ($word, $has) = ('', 0);
    my $end_word = sub { push @words, $word if $has; ($word, $has) = ('', 0) };
    my $end_cmd  = sub { $end_word->(); push @commands, { words => [@words], body => '' } if @words; @words = () };
    my $i = 0;
    my $n = length $s;
    while ($i < $n) {
        my $c = substr $s, $i, 1;
        if ($c eq '\\') {
            if (substr($s, $i + 1, 1) eq "\n") { $i += 2; next }
            $word .= substr $s, $i + 1, 1; $has = 1; $i += 2; next;
        }
        if ($c eq "'") {
            my $e = index $s, "'", $i + 1; $e = $n if $e < 0;
            $word .= substr $s, $i + 1, $e - $i - 1; $has = 1; $i = $e + 1; next;
        }
        if ($c eq '"') {
            $has = 1; $i++;
            while ($i < $n and (my $d = substr $s, $i, 1) ne '"') {
                if ($d eq '\\') { $word .= substr $s, $i + 1, 1; $i += 2; next }
                if ($d eq '`' or substr($s, $i, 2) eq '$(') { ($i, my $sub) = substitution($s, $i); push @inner, $sub; $word .= '_'; next }
                $word .= $d; $i++;
            }
            $i++; next;
        }
        if ($c eq '`' or substr($s, $i, 2) eq '$(' or substr($s, $i, 2) =~ /^[<>]\($/) {
            ($i, my $sub) = substitution($s, $i); push @inner, $sub; $word .= '_'; $has = 1; next;
        }
        if ($c eq '#' and !$has) { my $e = index $s, "\n", $i; $i = $e < 0 ? $n : $e; next }
        if (substr($s, $i) =~ /^<<(-?)[ \t]*(['"\\]?)([\w.-]+)/ and substr($s, $i, 3) ne '<<<') {
            my $len = length $&;
            my ($quote, $tag) = ($2, $3);
            $len++ if $quote eq "'" or $quote eq '"';
            $end_word->(); push @heredocs, $tag; $i += $len; next;
        }
        if ($c eq '<' or $c eq '>') {    # redirection: drop the file name too
            if ($word =~ /^\d+$/) { ($word, $has) = ('', 0) } else { $end_word->() }
            substr($s, $i) =~ /^(?:<<<|>>|<>|>\||[<>])&?[ \t]*(?:'[^']*'|"[^"]*"|[^\s;&|<>()]*)/;
            $i += length $&; next;
        }
        if ($c =~ /[ \t\r]/) { $end_word->(); $i++; next }
        if ($c =~ /[;&|()\n]/) {
            $end_cmd->(); $i++;
            if ($c eq "\n") {
                while (defined(my $tag = shift @heredocs)) {
                    my $body = '';
                    while ($i < $n) {
                        my $e = index $s, "\n", $i; $e = $n if $e < 0;
                        my $line = substr $s, $i, $e - $i; $i = $e + 1;
                        (my $trim = $line) =~ s/^\t+//;
                        last if $trim eq $tag;
                        $body .= "$line\n";
                    }
                    $commands[-1]{body} = $body if @commands;
                }
            }
            next;
        }
        $word .= $c; $has = 1; $i++;
    }
    $end_cmd->();
    for my $cmd (@commands) {
        my $hit = check($depth, $cmd->{body}, @{ $cmd->{words} });
        return $hit if defined $hit;
    }
    for my $sub (@inner) { my $hit = scan($sub, $depth + 1); return $hit if defined $hit }
    return undef;
}

# $(...) or `...` starting at $i: returns the position after it and its content.
sub substitution {
    my ($s, $i) = @_;
    if (substr($s, $i, 1) eq '`') {
        my $e = index $s, '`', $i + 1; $e = length $s if $e < 0;
        return ($e + 1, substr $s, $i + 1, $e - $i - 1);
    }
    my ($start, $level, $quote, $j) = ($i + 2, 1, '', $i + 2);
    for (; $j < length $s; $j++) {
        my $c = substr $s, $j, 1;
        if ($quote) { $j++ if $c eq '\\' and $quote eq '"'; $quote = '' if $c eq $quote; next }
        if ($c eq '\\') { $j++; next }
        if ($c eq "'" or $c eq '"') { $quote = $c; next }
        $level++ if $c eq '(';
        last if $c eq ')' and --$level == 0;
    }
    return ($j + 1, substr $s, $start, $j - $start);
}

# Drop leading options; $with_value matches the options whose value is the next word.
sub skip_options {
    my ($with_value, @w) = @_;
    while (@w and $w[0] =~ /^-./) {
        my $o = shift @w;
        last if $o eq '--';
        shift @w if $o =~ /^(?:$with_value)$/;
    }
    return @w;
}

sub check {
    my ($depth, $body, @w) = @_;
    return undef if $depth > 8;
    while (@w) {
        if ($w[0] =~ /^\w+\+?=/ or $w[0] =~ /^(?:if|then|else|elif|do|while|until|!|\{|command|exec|nohup|builtin)$/) { shift @w; next }
        if ($w[0] eq 'time') { shift @w; @w = skip_options('-[fo]', @w); next }
        if ($w[0] =~ m{(?:^|/)sudo$}) { shift @w; @w = skip_options('-[ugph]', @w); next }
        if ($w[0] =~ m{(?:^|/)env$}) { shift @w; @w = skip_options('-[uCS]', @w); next }
        if ($w[0] =~ m{(?:^|/)nice$}) { shift @w; @w = skip_options('-n', @w); next }
        if ($w[0] =~ m{(?:^|/)g?timeout$}) { shift @w; @w = skip_options('-[ks]', @w); shift @w; next }
        if ($w[0] =~ m{(?:^|/)xargs$}) { shift @w; @w = skip_options('-[IiLnPsdEa]', @w); next }
        last;
    }
    return undef unless @w;
    my $path = shift @w;
    (my $p = $path) =~ s{.*/}{};

    if ($SHELL{$p}) {
        while (@w and $w[0] =~ /^[-+]/) {
            my $o = shift @w;
            return scan(shift(@w), $depth + 1) if $o =~ /^-\w*c\w*$/ and @w;
            shift @w if $o =~ /^[-+]o$/;
        }
        return @w ? check($depth + 1, '', @w) : scan($body, $depth + 1);
    }
    return scan(join(' ', @w), $depth + 1) if $p eq 'eval';
    if ($p eq 'ssh') { @w = skip_options('-[bcDEeFIiJLlmOopQRSWw]', @w); shift @w; return scan(join(' ', @w), $depth + 1) }
    if ($p eq 'find') {
        for my $k (0 .. $#w) { return check($depth + 1, '', @w[$k + 1 .. $#w]) if $w[$k] =~ /^-(?:exec|execdir|ok)$/ }
        return undef;
    }

    if ($p =~ /^(?:docker|podman|nerdctl|docker-compose|podman-compose)$/) {
        my $compose = $p =~ /-compose$/;
        @w = skip_options('-[cHl]|--context|--host|--config|--log-level', @w) unless $compose;
        shift @w if !$compose and @w and $w[0] eq 'container';
        if (!$compose and @w and $w[0] eq 'compose') { shift @w; $compose = 1 }
        @w = skip_options('-[fp]|--file|--project-name|--profile|--env-file|--project-directory|--parallel|--ansi|--progress', @w) if $compose;
        my $sub = shift @w;
        return undef unless defined $sub and $sub =~ /^(?:exec|run)$/;
        my $values = '-[euwvplmhc]|--(?:env|env-file|user|workdir|volume|publish|label|memory|hostname|name|network|net|entrypoint'
            . '|mount|platform|index|add-host|cpus|pull|restart|ulimit|tmpfs|dns|cap-add|cap-drop|detach-keys|link|expose|gpus)';
        my @before = @w;
        @w = skip_options($values, @w);
        shift @w;
        for my $k (0 .. $#before) {    # --entrypoint phpunit
            my $e = $before[$k] =~ /^--entrypoint=(.+)/ ? $1 : $before[$k] eq '--entrypoint' ? $before[$k + 1] : undef;
            return check($depth + 1, '', $e, @w) if defined $e and length $e;
        }
        return check($depth + 1, $body, @w);
    }
    if ($p =~ /^(?:kubectl|oc)$/) {
        return undef unless grep { $_ eq 'exec' } @w;
        while (@w) { return check($depth + 1, $body, @w) if shift(@w) eq '--' }
        return undef;
    }

    return 'dw init' if $p eq 'dw' and @w and $w[0] eq 'init';
    return info_only(@w) ? undef : $p if $RUNNER{$p};
    if ($p eq 'sail') {
        return 'sail test' if @w and $w[0] =~ /^(?:test|dusk|phpunit|pest)$/;
        return artisan(@w[1 .. $#w]) if @w and $w[0] =~ /^(?:artisan|art)$/;
        return check($depth + 1, '', @w);
    }
    if ($p =~ /^php[\d.]*$/) {
        @w = skip_options('-[dcz]', @w);
        return @w ? check($depth + 1, '', @w) : undef;
    }
    return artisan(@w) if $p eq 'artisan';
    if ($p =~ /^composer(?:\.phar)?$/) {
        @w = skip_options('-d|--working-dir', @w);
        my $sub = shift @w; return undef unless defined $sub;
        if ($sub =~ /^run(?:-script)?$/) { @w = skip_options('--timeout', @w); return @w && $w[0] =~ $TEST_NAME ? "composer $w[0]" : undef }
        if ($sub eq 'exec') { @w = skip_options('', @w); return check($depth + 1, '', @w) }
        return $sub =~ $TEST_NAME ? "composer $sub" : undef;
    }
    if ($p eq 'go') {
        @w = skip_options('-C', @w);
        return @w && $w[0] eq 'test' ? 'go test' : undef;
    }
    if ($p =~ /^(?:npm|yarn|pnpm|bun|npx|pnpx|bunx)$/) {
        @w = skip_options('-[FCwp]|--(?:filter|prefix|dir|workspace|cwd|package)', @w);
        return undef unless @w;
        return check($depth + 1, '', @w) if $p =~ /x$/;
        my $sub = shift @w;
        if ($sub eq 'workspace') { shift @w; $sub = shift @w; return undef unless defined $sub }
        return "$p $sub" if $sub =~ /^(?:t|tst|it)$/ or $sub =~ $TEST_NAME;
        if ($sub =~ /^(?:run|run-script|rum)$/) { @w = skip_options('-[FCw]|--(?:filter|workspace)', @w); return @w && $w[0] =~ $TEST_NAME ? "$p run $w[0]" : undef }
        if ($sub =~ /^(?:exec|x|dlx)$/) { @w = skip_options('-[cp]|--package', @w); return check($depth + 1, '', @w) }
        return $RUNNER{$sub} && !info_only(@w) ? "$p $sub" : undef;
    }
    if ($p eq 'node') {
        return 'node --test' if grep { $_ eq '--test' } @w;
        @w = skip_options('-r|--require|--import|--loader', @w);
        (my $script = $w[0] // '') =~ s{.*/|\.[cm]?js$}{}g;
        return $RUNNER{$script} ? $script : undef;
    }
    if ($p =~ /^python[\d.]*$/) {
        return "python -m $w[1]" if @w > 1 and $w[0] eq '-m' and $w[1] =~ /^(?:pytest|unittest|nose2?|tox)$/;
        return 'manage.py test' if @w > 1 and $w[0] =~ /(?:^|\/)manage\.py$/ and $w[1] =~ /^(?:test|flush)$/;
        return undef;
    }
    if ($p =~ /^(?:uv|poetry|pipenv|rye|hatch|pdm)$/ or $p eq 'bundle') {
        my $sub = shift @w;
        return undef unless defined $sub and $sub =~ /^(?:run|exec)$/;
        @w = skip_options('--with|--python|--extra|--group', @w);
        return check($depth + 1, '', @w);
    }
    return @w && $w[0] =~ /^(?:test|spec)(?::.*)?$|^db:(?:drop|reset|purge)/ ? "$p $w[0]" : undef if $p =~ /^(?:rails|rake)$/;
    if ($p =~ /^(?:cargo|deno|dotnet|swift|flutter|dart|mvn|mvnw|gradle|gradlew)$/) {
        for my $a (grep { !/^[-+]/ } @w) {
            return "$p $a" if $a =~ /^(?::?[\w:-]*:)?(?:test|nextest)\w*$/ or ($a =~ /^(?:verify|check)$/ and $p =~ /^(?:mvn|gradle)/);
            last if $p =~ /^(?:cargo|deno|dotnet|swift|flutter|dart)$/;
        }
        return undef;
    }
    if ($p =~ /^(?:make|gmake|just|task)$/) {
        for my $a (skip_options('-[fCI]|--(?:file|directory)', @w)) { return "$p $a" if $a =~ $TEST_NAME }
        return undef;
    }
    return undef;
}

sub artisan {
    for my $a (@_) {
        next if $a =~ /^-/;
        return "artisan $a" if $a =~ /^(?:test|dusk|pest)$/;
        # passport:install runs migrate by itself. migrate:status only reads.
        return "db: artisan $a" if $a =~ /^(?:migrate(?!:status$)(?::[\w-]+)?|db:(?:wipe|seed)|passport:(?:install|client))$/;
        return undef;
    }
    return undef;
}

sub info_only { return @_ == 1 && $_[0] =~ /^(?:--version|-V|--help|-h|--list-tests)$/ }
