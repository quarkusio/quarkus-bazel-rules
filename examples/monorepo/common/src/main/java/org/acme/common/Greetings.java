package org.acme.common;

public final class Greetings {
  private Greetings() {}

  public static String hello(String service) {
    return "Hello from " + service;
  }
}
