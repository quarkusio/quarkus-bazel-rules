package org.acme.svc09;

import jakarta.ws.rs.GET;
import jakarta.ws.rs.Path;
import org.acme.common.Greetings;

@Path("/hello")
public class GreetingResource {

  @GET
  public String hello() {
    return Greetings.hello("svc09");
  }
}
