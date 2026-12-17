# Validates YoctoKit distro configuration once the base configuration is parsed.

addhandler yoctokit_sanity_eventhandler
yoctokit_sanity_eventhandler[eventmask] = "bb.event.ConfigParsed"
python yoctokit_sanity_eventhandler() {
    import yoctokit.sanity

    errors, warnings = yoctokit.sanity.validate_config(e.data)
    for warning in warnings:
        bb.warn("YoctoKit: %s" % warning)
    if errors:
        bb.fatal("YoctoKit configuration errors:\n  - " + "\n  - ".join(errors))
}
