#!/usr/bin/perl

# Options that users can add to $Conf{RsyncArgsExtra}, and large inode numbers

use strict;
use warnings;

use FindBin;
use Test::More;
use lib "$FindBin::Bin/lib";
use TestRsyncBpc;

srand(1);
my $large = join(" ", map { int(rand(100000)) } 1 .. 200000) . "\n";

sub setup
{
    start();
    client("large" => $large, "small" => "small\n", "same" => "same\n");
    return tree($Client);
}

foreach my $option ( "-z", "-zz" ) {
    subtest(
        "compressed transfer with $option" => sub {
            @Options = ($option);
            my @trees = (setup());
            is(backup(), 0, "first backup");
            my $middle = substr($large, 0, 600000) . " changed " . substr($large, 600000);
            foreach my $changed ( $large . $large, $middle, "start $large", substr($large, 0, 500000), "x" . substr($large, 300000) ) {
                client("large" => $changed, "small" => "small " . length($changed) . "\n");
                push(@trees, tree($Client));
                is(backup(), 0, "the large file was changed");
            }
            @Options = ();
            is(join(" ", map { wrong($_, $trees[$_]) } nums()), "", "all backups are right");
        }
    );
}

foreach my $option ( "--inplace", "--append", "--append-verify" ) {
    subtest(
        $option => sub {
            my @trees = (setup());
            is(backup(), 0, "first backup");
            client("large" => $large . "more\n", "small" => "changed\n");
            push(@trees, tree($Client), tree($Client));
            @Options = ($option, "--no-partial");
            isnt(backup(), 0, "exits with an error");
            @Options = ();
            is(backup(),                                                0,  "without the option");
            is(join(" ", map { wrong($_, $trees[$_]) } 0, (nums())[-1]), "", "the first and the last backup are right");
        }
    );
}

subtest(
    "inode numbers above 2^31 and 2^32" => sub {
        my @trees = (setup());
        client("link" => "= small");
        @trees = (tree($Client));
        $Inode = 2**31 - 1000 - 4;
        is(backup(), 0, "first backup");
        foreach my $inode ( 2**31 + 100, 2**32 - 1004, 2**32 + 100 ) {
            client("large" => "$inode $large", "new$inode" => "$inode\n", "other$inode" => "= new$inode", "small" => "$inode\n");
            push(@trees, tree($Client));
            $Inode = $inode;
            is(backup(), 0, "next backup with $inode") or diag(`head -3 $Dir/log`);
        }
        foreach my $inode ( "9223372036854775807", "9223372036854775808" ) {
            $Inode = $inode;
            isnt(backup(), 0, "no backup with $inode, since there are no higher numbers for it");
        }
        is(join(" ", map { wrong($_, $trees[$_]) } (nums())[0 .. 3]), "", "all backups are right");
    }
);

done_testing();
