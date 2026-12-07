# NeXTerm.app: built with pb_makefiles/app.make on the guest (gnumake). No nib.
# Written in the form that Project Builder writes for PB.project.
NAME = NeXTerm
PROJECTVERSION = 2.8
PROJECT_TYPE = Application
LANGUAGE = English
CLASSES = NTAppDelegate.m NTSession.m NTTermView.m NTTermViewInput.m NTGlyphs.m NTWindowController.m \
          NTTestHook.m NTTestHookView.m NTTestHookInput.m NTTestHookFind.m NTFindPanel.m NTUTF8.m NTAlert.m \
          NTPane.m NTPaneTree.m NTTabBar.m NTTestHookTabs.m NTTestHookPanes.m \
          NTProfile.m NTPrefsPanel.m NTTestHookPrefs.m NTTestHookApply.m NTTestHookPanel.m
HFILES = NTAppDelegate.h NTSession.h NTTermView.h NTGlyphs.h NTWindowController.h NTTestHook.h \
         NTFindPanel.h NTUTF8.h NTAlert.h ntpty.h NTPane.h NTPaneTree.h NTTabBar.h \
         NTProfile.h NTPrefsPanel.h
MFILES = main.m
# The core (C89, shared with the Mac tests). VPATH in Makefile.postamble finds these files in CORE_DIR.
CORE_DIR = ../core
CORE_CFILES = ntdump.c ntenc.c ntkeys.c ntmouse.c ntparse.c ntreply.c ntscreen.c ntscroll.c ntsearch.c \
              ntselect.c ntutf8.c ntwidth.c nttheme.c
CFILES = ntpty.c $(CORE_CFILES)
OTHERSRCS = Makefile Makefile.postamble NeXTerm.iconheader
GLOBAL_RESOURCES = NeXTerm.tiff
MAKEFILEDIR = $(NEXT_ROOT)/NextDeveloper/Makefiles/pb_makefiles
CODE_GEN_STYLE = DYNAMIC
MAKEFILE = app.make
NEXTSTEP_INSTALLDIR = /LocalApps
OTHER_CFLAGS = -Wall -I../core
LIBS =
DEBUG_LIBS = $(LIBS)
PROF_LIBS = $(LIBS)
FRAMEWORKS = -framework AppKit -framework Foundation
# Workspace refuses a wrapper whose executable has no __ICON,app section
# ("Cannot exec ...: (not a valid program)"). NeXTerm.tiff is made by tools/gen-icon.py.
ICONSECTIONS = -sectcreate __ICON app NeXTerm.tiff
NEXTSTEP_OBJCPLUS_COMPILER = /usr/bin/cc
include $(MAKEFILEDIR)/platform.make
-include Makefile.preamble
include $(MAKEFILEDIR)/$(MAKEFILE)
-include Makefile.postamble
-include Makefile.dependencies
