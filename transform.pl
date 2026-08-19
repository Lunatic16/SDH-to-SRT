#!/usr/bin/env perl
# Reads whole input from STDIN, writes transformed text to STDOUT.
# Match counts per category are written to the file descriptor given
# in $ENV{SDH_COUNT_FD} (defaults to none / not written) as lines like
# "parens=3".
use strict;
use warnings;

local $/;               # slurp mode
my $orig_text = <STDIN>;
my $text = $orig_text;

my %count = (parens => 0, brackets => 0, braces => 0, music => 0, speakers => 0, blanks => 0);

# Non-greedy-equivalent, nesting-aware removal: loop the substitution
# until no more matches are found so "((a) b)" is fully stripped
# rather than leaving stray delimiters behind. The character class
# excludes \n so an unbalanced/stray delimiter can never cause a match
# to swallow content across multiple lines (e.g. subtitle numbers and
# timestamps between two unrelated cue blocks).
sub strip_balanced {
    my ($str, $open, $close, $counter_ref) = @_;
    my $re = qr/\Q$open\E[^\Q$open\E\Q$close\E\n]*?\Q$close\E/;
    while (1) {
        my $n = ($str =~ s/$re//g);
        last unless $n;
        $$counter_ref += $n;
    }
    return $str;
}

$text = strip_balanced($text, '(', ')', \$count{parens})   if $ENV{SDH_DO_PARENS};
$text = strip_balanced($text, '[', ']', \$count{brackets}) if $ENV{SDH_DO_BRACKETS};
$text = strip_balanced($text, '{', '}', \$count{braces})   if $ENV{SDH_DO_BRACES};

# Music note cues: "♪ some lyrics ♪" (paired) or a lone trailing "♪"
# marking a musical line. Handle paired notes first, then strays.
# Matches are restricted to a single line (see strip_balanced comment
# above) so a stray unpaired note doesn't swallow unrelated cues.
if ($ENV{SDH_DO_MUSIC}) {
    $count{music} += () = $text =~ /\x{266A}[^\x{266A}\n]*?\x{266A}/g;
    $text =~ s/\x{266A}[^\x{266A}\n]*?\x{266A}//g;
    my $stray = () = $text =~ /\x{266A}/g;
    $count{music} += $stray;
    $text =~ s/\x{266A}//g;
}

# Speaker labels: a leading dialogue dash ("- Hello") or an ALL-CAPS
# cue like "JOHN:" / "NARRATOR (V.O.):" at the start of a line.
if ($ENV{SDH_DO_SPEAKERS}) {
    $count{speakers} += () = $text =~ /^-\s+/mg;
    $text =~ s/^-\s+//mg;
    $count{speakers} += () = $text =~ /^[A-Z][A-Z0-9 '.]*:\s*/mg;
    $text =~ s/^[A-Z][A-Z0-9 '.]*:\s*//mg;
}

# Whitespace cleanup: collapse doubled spaces and trim line edges.
$text =~ s/[ \t]+/ /g;
$text =~ s/^ +| +$//mg;

# Drop lines that became empty as a *result* of stripping (e.g. an SDH
# cue where the speaker description sits alone on its own line, like
# "(Raymond and others)" directly above the dialogue line) -- otherwise
# a blank line ends up sitting *inside* a subtitle block, which breaks
# SRT parsing (a blank line is supposed to mean "end of cue"). Genuine
# separator blank lines between cues were already empty before any
# stripping happened, so they're left untouched here.
sub collapse_emptied_lines {
    my ($orig, $processed, $counter_ref) = @_;
    my @orig_lines = split /\n/, $orig, -1;
    my @new_lines  = split /\n/, $processed, -1;

    # Safety net: substitutions above never add/remove newlines, so the
    # line counts should always match. If something unexpected caused a
    # drift, skip collapsing rather than risk misaligning lines.
    return $processed if @orig_lines != @new_lines;

    my @out;
    for my $i (0 .. $#new_lines) {
        my $orig_trimmed = $orig_lines[$i];
        $orig_trimmed =~ s/^\s+|\s+$//g;
        my $new_line = $new_lines[$i];
        if ($orig_trimmed ne '' && $new_line eq '') {
            $$counter_ref += 1;
            next;   # drop the now-empty line entirely, don't keep a blank
        }
        push @out, $new_line;
    }
    return join("\n", @out);
}

$text = collapse_emptied_lines($orig_text, $text, \$count{blanks});

print $text;

if (my $fd = $ENV{SDH_COUNT_FD}) {
    open(my $cfh, '>&=', $fd) or die "Cannot open count FD $fd: $!";
    print $cfh "$_=$count{$_}\n" for sort keys %count;
    close $cfh;
}
