#!/usr/bin/perl

# If rsync_bpc is interrupted, the previous backup must still be complete, and the next backup too.
#
#     make && prove t/
#
# rsync_bpc is killed before each of the steps that change something on the disk, or stopped with SIGINT, as
# BackupPC does it, or no files can be created anymore from there on, as on a disk without free inodes, or just this
# step fails.  A small library that is loaded with LD_PRELOAD counts the steps, so a C compiler and rsync are needed.
# Steps are changes of directories: files that are created, renamed, linked or removed.  Everything is done in a
# temporary directory.
#
# By default just each 7th step is tested, which takes about a minute.  With TEST_ALL_STEPS=1 all of them are
# tested.  A different program can be tested with RSYNC_BPC=/path/to/rsync_bpc.

use strict;
use warnings;

use File::Find;
use File::Path;
use FindBin;
use Test::More;
use lib "$FindBin::Bin/lib";
use TestRsyncBpc;

my $Every = $ENV{TEST_ALL_STEPS} ? 1 : 7;

#
# Changed, new and deleted files and directories, and hardlinks with more and fewer names, and with names that
# are moved to another directory
#
my @Moved = (1 .. 8);
client(map { ($_ => "first $_\n" x 20) } qw(same changed deleted dir/file gone/file gone/sub/file a d/less more other1 back/x kept));
client("gone/kept" => "= kept", "gone/sub/kept" => "= kept");
client(less2 => "= d/less", "d/less3" => "= d/less", "d/more2" => "= more", other2 => "= other1", other3 => "= other1");
client(map { ("m$_/anchor" => "moved $_\n" x 20, "m$_/from/old" => "= m$_/anchor", "m$_/from/file" => "$_\n", "m$_/to/file" => "$_\n") } @Moved);
is(backup(), 0, "first backup") or diag(`cat $Dir/log`);
my $First = tree($Client);
is(join(" ", wrong(0, $First)), "", "it is complete");

unlink("$Client/$_") foreach ( qw(deleted d/less less2 other1 other2 other3) );
rmtree("$Client/gone");
client(changed => "changed\n", new => "new\n", "dir2/new" => "new 2\n", "dir2/more3" => "= more", a => "= same");
client(other2 => "other contents\n", other3 => "= other2", "dir/new1" => "new link\n", new2 => "= dir/new1", "back/y" => "y\n");
foreach my $i ( @Moved ) {
    unlink("$Client/m$i/from/old");
    client("m$i/to/new" => "= m$i/anchor");
}
my $Second = tree($Client);
copy("$Dir/$_", "$Dir/$_.saved") foreach ( qw(pool client) );
is(backup(), 0, "second backup");
my $AllSteps = $Steps;
cmp_ok($AllSteps, ">", 100, "number of steps");
is(join(" ", wrong(1, $Second)), "", "it is complete");
is(join(" ", wrong(0, $First)),  "", "the previous one is unchanged");

sub interrupted
{
    my($how, $signal) = @_;
    my(@previous, @next);

    for ( my $step = 1 ; $step <= $AllSteps ; $step += $Every ) {
        foreach my $name ( qw(pool client) ) {
            copy("$Dir/$name.saved", "$Dir/$name");
        }
        my $status = backup($step, $signal);
        my $when   = "$how before step $step";
        push(@previous, map {"$_ ($when)"} wrong(0, $First));
        if ( !$status ) {
            #
            # a signal is ignored if everything is already transferred
            #
            push(@previous, "exit status 0 ($when)") if ( $signal == 9 );
            push(@next, map {"$_ ($when, with exit status 0)"} wrong((nums())[-1], $Second));
        }
        #
        # the files that were stored by the interrupted backup are changed again
        #
        client("after" => "after\n");
        unlink("$Client/$_") foreach ( qw(more new dir2/more3 back/y kept), map {"m$_/anchor"} @Moved );
        my $third = tree($Client);
        backup() == 0 or push(@next, "exit status of the next backup ($when)");
        my $last = (nums())[-1];
        push(@next,     map {"$_ ($when)"} wrong($last, $third));
        push(@previous, map {"$_ ($when, and after the next backup)"} wrong(0, $First));
        #
        # the next backup must save the files that it changes
        #
        unlink("$Client/$_") foreach ( qw(same new2 other3 d/more2), map {"m$_/to/new"} @Moved );
        client("dir/new1" => "changed again\n");
        my $fourth = tree($Client);
        backup() == 0 or push(@next, "exit status of another backup ($when)");
        push(@next,     map {"$_ ($when, and after another backup)"} wrong($last, $third), wrong((nums())[-1], $fourth));
        push(@previous, map {"$_ ($when, and after another backup)"} wrong(0, $First));
    }
    is(join("\n", splice(@previous, 0, 20)), "", "the previous backup is always complete");
    is(join("\n", splice(@next, 0, 20)),     "", "the next backup is always complete");
}

subtest("killed"                 => sub { interrupted("killed",  9) });
subtest("stopped with SIGINT"    => sub { interrupted("stopped", 2) });
subtest("no free inodes anymore" => sub { interrupted("full",    0) });
subtest("a single error"         => sub { interrupted("error",  -1) });

#
# A restore combines the attributes of several backups.  It must not store the result in one of them, not even
# if there are so many directories that the cache is full, and some of them have to be written again.
#
subtest(
    "restore doesn't change a backup" => sub {
        start();
        client(map { ("dir$_/file" => "$_\n") } 1 .. 1000);
        backup();
        my $first = tree($Client);
        client(map { ("dir$_/later" => "$_\n") } 1 .. 20);
        backup();
        foreach my $i ( 1 .. 20 ) {
            #
            # as if this was interrupted before the previous attrib file was removed
            #
            my($name) = glob("$Pc/1/f%2f/fdir$i/attrib_*");
            $name =~ s{.*/}{};
            (my $other = $name) =~ s/_(.)/$1 eq "0" ? "_1" : "_0"/e;
            writeFile("$Pc/1/f%2f/fdir$i/$other", "");
            utime(1, 1, "$Pc/1/f%2f/fdir$i/$other");
        }
        my $files = sub { my @list; find({no_chdir => 1, wanted => sub { push(@list, "$_ " . (stat($_))[9]) }}, $_[0]); join("\n", sort(@list)) };
        my $before = $files->($Pc);
        is(scalar(wrong(0, $first)), 0, "$_. restore") foreach ( 1, 2 );
        ok($files->($Pc) eq $before, "nothing is changed");
    }
);

done_testing();
